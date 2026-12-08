import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'actions.dart';
import 'live.dart';
import 'llm.dart';
import 'models.dart';
import 'storage.dart';
import 'sync.dart';

const syncPort = 47800;
const maxMessages = 500;
const releasesUrl = 'https://github.com/ErenFRT/jarvis/releases/latest';

/// Uygulamanın beyni: sohbet, hafıza, ses ve cihazlar arası eşitleme.
class JarvisController extends ChangeNotifier {
  final Store _store = Store();
  final FlutterTts _tts = FlutterTts();
  final bool isDesktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  String get deviceName => isDesktop ? 'pc' : 'phone';

  Settings settings = Settings.empty;
  List<ChatMessage> messages = [];
  List<MemoryItem> memory = [];
  int clearedBefore = 0;
  bool busy = false;

  final _noticeCtrl = StreamController<String>.broadcast();
  Stream<String> get notices => _noticeCtrl.stream;

  // Bilgisayar tarafı
  SyncHost? host;
  String hostToken = '';
  List<String> localIps = [];

  // Telefon tarafı
  SyncClient? client;
  Pairing? pairing;

  bool get linked => isDesktop ? (host?.clientCount ?? 0) > 0 : (client?.connected ?? false);
  List<MemoryItem> get activeMemory => memory.where((m) => !m.deleted).toList();

  Future<void> init() async {
    await _store.init();
    settings = _store.loadSettings();
    messages = _store.loadMessages();
    memory = _store.loadMemory();
    clearedBefore = _store.getInt('cleared_before');
    try {
      await _tts.setLanguage('tr-TR');
      if (Platform.isAndroid) await _tts.setSpeechRate(0.5);
    } catch (_) {}
    if (isDesktop) {
      await _startHost();
    } else {
      pairing = _store.loadPairing();
      if (pairing != null) _startClient(pairing!);
    }
    notifyListeners();
  }

  void _notice(String s) => _noticeCtrl.add(s);

  String _newToken() {
    final r = Random.secure();
    return base64Url.encode(List.generate(18, (_) => r.nextInt(256)));
  }

  // ---------------- Eşleşme: bilgisayar ----------------

  Future<void> _startHost() async {
    hostToken = _store.getString('host_token') ?? _newToken();
    await _store.setString('host_token', hostToken);
    localIps = await lanAddresses();
    host = SyncHost(
      port: syncPort,
      token: hostToken,
      onConnect: (ws) {
        host?.send(ws, _stateMsg());
        _notice('Telefon bağlandı');
        notifyListeners();
      },
      onDisconnect: () => notifyListeners(),
      onMessage: (m, ws) => _onSync(m, from: ws),
    );
    try {
      await host!.start();
    } catch (e) {
      _notice('Eşleşme sunucusu başlatılamadı: $e');
    }
  }

  String pairPayload() =>
      jsonEncode({'app': 'jarvis', 'v': 1, 'h': localIps, 'p': syncPort, 't': hostToken});

  Future<void> refreshIps() async {
    localIps = await lanAddresses();
    notifyListeners();
  }

  /// Yeni kod üretir; eski telefonların bağlantısı kesilir.
  Future<void> regenerateToken() async {
    await host?.stop();
    await _store.setString('host_token', _newToken());
    await _startHost();
    notifyListeners();
  }

  // ---------------- Eşleşme: telefon ----------------

  void _startClient(Pairing p) {
    client?.dispose();
    client = SyncClient(
      pairing: p,
      onConnect: () {
        client?.send(_stateMsg());
        _notice('Bilgisayara bağlandı');
        notifyListeners();
      },
      onDisconnect: () => notifyListeners(),
      onMessage: (m) => _onSync(m),
    );
    client!.start();
  }

  void reconnect() => client?.poke();

  /// QR içeriğini okur. Hata varsa mesajını döndürür.
  Future<String?> pairWithQr(String raw) async {
    try {
      final j = jsonDecode(raw);
      if (j is! Map || j['app'] != 'jarvis') return 'Bu bir Jarvis QR kodu değil.';
      final p = Pairing(
        hosts: List<String>.from(j['h'] as List),
        port: (j['p'] as num).toInt(),
        token: j['t'] as String,
      );
      if (p.hosts.isEmpty) return 'Bilgisayar ağa bağlı görünmüyor.';
      pairing = p;
      await _store.savePairing(p);
      _startClient(p);
      notifyListeners();
      return null;
    } catch (_) {
      return 'QR kodu okunamadı.';
    }
  }

  Future<void> unpair() async {
    client?.dispose();
    client = null;
    pairing = null;
    await _store.clearPairing();
    notifyListeners();
  }

  // ---------------- Eşitleme ----------------

  Map<String, dynamic> _stateMsg() => {
        'type': 'state',
        'settings': settings.toJson(),
        'messages': messages.map((m) => m.toJson()).toList(),
        'memory': memory.map((m) => m.toJson()).toList(),
        'clearedBefore': clearedBefore,
      };

  void _broadcast(Map<String, dynamic> m) {
    if (isDesktop) {
      host?.broadcast(m);
    } else {
      client?.send(m);
    }
  }

  void _reply(Map<String, dynamic> m, dynamic from) {
    if (isDesktop && from is WebSocket) {
      host?.send(from, m);
    } else {
      client?.send(m);
    }
  }

  Future<void> _onSync(Map<String, dynamic> m, {WebSocket? from}) async {
    try {
      switch (m['type']) {
        case 'state':
          final cb = ((m['clearedBefore'] as num?) ?? 0).toInt();
          if (cb > clearedBefore) _applyClear(cb);
          final s = Settings.fromJson(Map<String, dynamic>.from(m['settings'] as Map));
          if (s.updatedAt > settings.updatedAt) settings = s;
          _mergeMessages((m['messages'] as List)
              .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e as Map))));
          _mergeMemory((m['memory'] as List)
              .map((e) => MemoryItem.fromJson(Map<String, dynamic>.from(e as Map))));
          await _persistAll();
          // Bilgisayar, birden fazla telefon varsa diğerlerine de dağıtır.
          if (isDesktop) host?.broadcast(_stateMsg(), except: from);
          notifyListeners();

        case 'msg':
          _mergeMessages([ChatMessage.fromJson(Map<String, dynamic>.from(m['message'] as Map))]);
          await _store.saveMessages(messages);
          if (isDesktop) host?.broadcast(m, except: from);
          notifyListeners();

        case 'memory':
          _mergeMemory((m['items'] as List)
              .map((e) => MemoryItem.fromJson(Map<String, dynamic>.from(e as Map))));
          await _store.saveMemory(memory);
          if (isDesktop) host?.broadcast(m, except: from);
          notifyListeners();

        case 'settings':
          final s = Settings.fromJson(Map<String, dynamic>.from(m['settings'] as Map));
          if (s.updatedAt > settings.updatedAt) {
            settings = s;
            await _store.saveSettings(settings);
            if (isDesktop) host?.broadcast(m, except: from);
            notifyListeners();
          }

        case 'clear':
          final cb = ((m['before'] as num?) ?? 0).toInt();
          if (cb > clearedBefore) {
            _applyClear(cb);
            await _persistAll();
            if (isDesktop) host?.broadcast(m, except: from);
            notifyListeners();
          }

        case 'action':
          final res = await LocalActions.run(Map<String, dynamic>.from(m['action'] as Map));
          _notice(res);
          _reply({'type': 'action_result', 'text': res}, from);

        case 'action_result':
          _notice('${isDesktop ? 'Telefon' : 'Bilgisayar'}: ${m['text']}');
      }
    } catch (e) {
      debugPrint('sync error: $e');
    }
  }

  void _mergeMessages(Iterable<ChatMessage> incoming) {
    final byId = {for (final m in messages) m.id: m};
    for (final m in incoming) {
      if (m.time <= clearedBefore) continue;
      byId.putIfAbsent(m.id, () => m);
    }
    final list = byId.values.toList()..sort((a, b) => a.time.compareTo(b.time));
    messages = list.length > maxMessages ? list.sublist(list.length - maxMessages) : list;
  }

  void _mergeMemory(Iterable<MemoryItem> incoming) {
    final byId = {for (final m in memory) m.id: m};
    for (final m in incoming) {
      final cur = byId[m.id];
      if (cur == null || (m.deleted && !cur.deleted)) byId[m.id] = m;
    }
    memory = byId.values.toList()..sort((a, b) => a.time.compareTo(b.time));
  }

  void _applyClear(int before) {
    clearedBefore = before;
    messages = messages.where((m) => m.time > before).toList();
  }

  Future<void> _persistAll() async {
    await _store.saveSettings(settings);
    await _store.saveMessages(messages);
    await _store.saveMemory(memory);
    await _store.setInt('cleared_before', clearedBefore);
  }

  // ---------------- Sohbet ----------------

  void _addMessage(ChatMessage m) {
    _mergeMessages([m]);
    _store.saveMessages(messages);
    _broadcast({'type': 'msg', 'message': m.toJson()});
    notifyListeners();
  }

  Future<void> send(String input) async {
    final text = input.trim();
    if (text.isEmpty || busy) return;
    await stopSpeaking();
    _addMessage(ChatMessage.create('user', text, deviceName));
    busy = true;
    notifyListeners();
    try {
      final history =
          messages.length > 30 ? messages.sublist(messages.length - 30) : List.of(messages);
      final raw = await Llm.chat(settings, _systemPrompt(), history);
      final parsed = parseReply(raw);
      final reply = parsed.text.isEmpty ? 'Tamamdır.' : parsed.text;
      _addMessage(ChatMessage.create('assistant', reply, deviceName));
      speak(reply);
      for (final a in parsed.actions) {
        await _runAction(a);
      }
    } on LlmException catch (e) {
      _notice(e.message);
    } catch (e) {
      _notice('Hata: $e');
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _runAction(Map<String, dynamic> a) async {
    final res = await _executeAction(a);
    if (res.isNotEmpty) _notice(res);
  }

  /// Komutu çalıştırır (gerekirse diğer cihaza yollar) ve sonucunu döndürür.
  Future<String> _executeAction(Map<String, dynamic> a) async {
    final type = '${a['type'] ?? ''}';
    if (type == 'remember') {
      final t = '${a['text'] ?? ''}'.trim();
      if (t.isEmpty) return '';
      addMemory(t);
      return 'Hafızaya eklendi: $t';
    }
    if (type == 'forget') {
      final q = '${a['text'] ?? ''}'.trim().toLowerCase();
      if (q.isEmpty) return '';
      var n = 0;
      for (final m in activeMemory) {
        if (m.text.toLowerCase().contains(q)) {
          deleteMemory(m.id);
          n++;
        }
      }
      return n > 0 ? '$n bilgi unutuldu.' : 'Hafızada böyle bir bilgi yok.';
    }
    var target = '${a['device'] ?? deviceName}';
    if (target != 'pc' && target != 'phone') target = deviceName;
    if (target == deviceName) return LocalActions.run(a);
    if (!linked) {
      return target == 'pc'
          ? 'Bilgisayar bağlı değil, komut gönderilemedi.'
          : 'Telefon bağlı değil, komut gönderilemedi.';
    }
    _broadcast({'type': 'action', 'action': a});
    return target == 'pc' ? 'Komut bilgisayara gönderildi.' : 'Komut telefona gönderildi.';
  }

  // ---------------- Canlı sesli sohbet (Gemini Live) ----------------

  bool get bargeIn => _store.getString('barge_in') == null
      ? !isDesktop
      : _store.getString('barge_in') == '1';

  Future<void> setBargeIn(bool v) async {
    await _store.setString('barge_in', v ? '1' : '0');
    notifyListeners();
  }

  /// Canlı sohbet başlatılamıyorsa nedenini döndürür.
  String? liveBlocker() {
    if (settings.liveApiKey.isEmpty) {
      return settings.provider == 'gemini'
          ? "Canlı sohbet için Ayarlar'dan Gemini API anahtarını ekle."
          : "Canlı sohbet Gemini ile çalışır. Ayarlar'a bir Gemini anahtarı ekle (ücretsiz).";
    }
    return null;
  }

  static Map<String, dynamic> _fn(
      String name, String desc, Map<String, Map<String, dynamic>> props, List<String> required) {
    return {
      'name': name,
      'description': desc,
      'parameters': {
        'type': 'OBJECT',
        'properties': props,
        if (required.isNotEmpty) 'required': required,
      },
    };
  }

  static const _deviceProp = {
    'type': 'STRING',
    'enum': ['pc', 'phone'],
    'description': 'Komutun çalışacağı cihaz. Boş bırakılırsa şu anki cihaz.',
  };

  List<Map<String, dynamic>> _liveFunctions() => [
        _fn('open_url', 'Bir web sitesini tarayıcıda açar.', {
          'url': {'type': 'STRING', 'description': 'https:// ile başlayan adres'},
          'device': _deviceProp,
        }, ['url']),
        _fn('search', 'Tarayıcıda Google araması açar.', {
          'query': {'type': 'STRING'},
          'device': _deviceProp,
        }, ['query']),
        _fn('open_app', 'Bilgisayarda bir uygulama açar (chrome, notepad, calc, explorer, spotify...).', {
          'name': {'type': 'STRING'},
          'device': _deviceProp,
        }, ['name']),
        _fn('set_alarm', 'Telefonda alarm kurar.', {
          'hour': {'type': 'INTEGER'},
          'minute': {'type': 'INTEGER'},
          'label': {'type': 'STRING'},
          'device': _deviceProp,
        }, ['hour', 'minute']),
        _fn('set_timer', 'Telefonda geri sayım zamanlayıcısı kurar.', {
          'seconds': {'type': 'INTEGER'},
          'label': {'type': 'STRING'},
          'device': _deviceProp,
        }, ['seconds']),
        _fn('remember', 'Kullanıcı hakkında kalıcı bir bilgiyi hafızaya kaydeder.', {
          'text': {'type': 'STRING'},
        }, ['text']),
        _fn('forget', 'Hafızadan bir bilgiyi siler.', {
          'text': {'type': 'STRING', 'description': 'Silinecek bilginin geçtiği kelime(ler)'},
        }, ['text']),
      ];

  LiveSession createLiveSession() {
    return LiveSession(
      apiKey: settings.liveApiKey,
      model: settings.liveModel,
      voice: settings.voice,
      systemPrompt: _systemPrompt(live: true),
      functionDeclarations: _liveFunctions(),
      bargeIn: bargeIn,
      onTool: (name, args) => _executeAction({...args, 'type': name}),
      onTurn: (user, jarvis) {
        if (user.isNotEmpty) _addMessage(ChatMessage.create('user', user, deviceName));
        if (jarvis.isNotEmpty) _addMessage(ChatMessage.create('assistant', jarvis, deviceName));
      },
    );
  }

  static const _days = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];

  String _fmtNow() {
    final d = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}.${d.year} ${_days[d.weekday - 1]}, saat ${two(d.hour)}:${two(d.minute)}';
  }

  String _systemPrompt({bool live = false}) {
    final mem = activeMemory.map((m) => '- ${m.text}').join('\n');
    final other = isDesktop ? 'phone' : 'pc';
    final name = settings.userName.trim();
    final base = '''
Sen JARVIS'sin: kullanıcının kişisel yapay zeka asistanı. Kısa, net, samimi ve hafif esprili konuş. Varsayılan dilin Türkçe; kullanıcı başka dilde konuşursa o dilde cevap ver. Cevapların sesli okunacağı için markdown, emoji ve uzun listelerden kaçın.
${name.isNotEmpty ? 'Kullanıcının adı: $name.' : ''}
Şu an: ${_fmtNow()}.
Çalıştığın cihaz: ${isDesktop ? 'bilgisayar (pc)' : 'telefon (phone)'}. ${linked ? 'Diğer cihaz ($other) bağlı, ona da komut gönderebilirsin.' : 'Diğer cihaz şu an bağlı değil.'}

Kullanıcı hakkında bildiklerin:
${mem.isEmpty ? '(henüz bir şey yok)' : mem}
''';
    if (live) {
      final recent = messages.length > 12 ? messages.sublist(messages.length - 12) : messages;
      final hist = recent.map((m) => '${m.isUser ? 'Kullanıcı' : 'Jarvis'}: ${m.text}').join('\n');
      return '''
$base
${hist.isEmpty ? '' : 'Son konuşmalarınız (bağlam için):\n$hist\n'}
Bu bir sesli sohbet. Doğal ve akıcı konuş, cümlelerin kısa olsun. Bir iş yapman gerekiyorsa sana verilen araçları (fonksiyonları) çağır; güncel bilgi gerekiyorsa Google aramasını kullan. Kullanıcı hakkında kalıcı bir bilgi öğrenirsen remember aracıyla kaydet.
''';
    }
    return '''
$base
Bir iş yapman gerekiyorsa cevabının sonuna bir veya birkaç komut ekle, her biri ayrı satırda:
<action>{"type":"...", ...}</action>
Kullanılabilir komutlar:
- {"type":"open_url","url":"https://...","device":"pc|phone"}
- {"type":"search","query":"...","device":"pc|phone"}
- {"type":"open_app","name":"chrome","device":"pc"}  (sadece bilgisayarda; örn. chrome, notepad, calc, explorer, spotify)
- {"type":"set_alarm","hour":7,"minute":30,"label":"...","device":"phone"}
- {"type":"set_timer","seconds":300,"label":"...","device":"phone"}
- {"type":"remember","text":"..."}  (kullanıcı hakkında kalıcı bir bilgi öğrendiğinde ya da "bunu hatırla" dediğinde)
- {"type":"forget","text":"..."}  (kullanıcı bir şeyi unutmanı istediğinde)
"device" yazmazsan komut bu cihazda çalışır. Gerek yoksa hiç <action> yazma. Komutun teknik detayını kullanıcıya anlatma; sadece ne yaptığını kısaca söyle.
''';
  }

  // ---------------- Hafıza ----------------

  void _memoryChanged() {
    _store.saveMemory(memory);
    _broadcast({'type': 'memory', 'items': memory.map((m) => m.toJson()).toList()});
    notifyListeners();
  }

  void addMemory(String text) {
    memory = [...memory, MemoryItem.create(text)];
    _memoryChanged();
  }

  void deleteMemory(String id) {
    memory = memory.map((m) => m.id == id ? m.markDeleted() : m).toList();
    _memoryChanged();
  }

  // ---------------- Ayarlar ----------------

  Future<void> saveSettings(Settings s) async {
    settings = s.copyWith(updatedAt: DateTime.now().millisecondsSinceEpoch);
    await _store.saveSettings(settings);
    _broadcast({'type': 'settings', 'settings': settings.toJson()});
    notifyListeners();
  }

  Future<void> clearHistory() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _applyClear(now);
    await _persistAll();
    _broadcast({'type': 'clear', 'before': now});
    notifyListeners();
  }

  // ---------------- Ses ----------------

  Future<void> speak(String text) async {
    if (!settings.speak) return;
    final clean = text.replaceAll(RegExp(r'[*#_`>]'), '');
    try {
      await _tts.speak(clean);
    } catch (_) {}
  }

  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
