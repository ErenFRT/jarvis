import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'package:url_launcher/url_launcher.dart';

import 'actions.dart';
import 'calendar.dart';
import 'system.dart';
import 'vision.dart';
import 'live.dart';
import 'llm.dart';
import 'models.dart';
import 'storage.dart';
import 'sync.dart';
import 'weather.dart';

const syncPort = 47800;
const maxMessages = 500;
const releasesUrl = 'https://github.com/ErenFRT/jarvis/releases/latest';

/// Uygulamanın beyni: sohbet, hafıza, ses, pano verileri ve cihazlar arası eşitleme.
class JarvisController extends ChangeNotifier {
  final Store _store = Store();
  final FlutterTts _tts = FlutterTts();
  final bool isDesktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  String get deviceName => isDesktop ? 'pc' : 'phone';

  Settings settings = Settings.empty;
  List<ChatMessage> messages = [];
  List<MemoryItem> memory = [];
  List<Reminder> reminders = [];
  int clearedBefore = 0;

  bool busy = false;
  String streamingText = '';

  final _noticeCtrl = StreamController<String>.broadcast();
  Stream<String> get notices => _noticeCtrl.stream;

  // Bilgisayar tarafı
  SyncHost? host;
  String hostToken = '';
  List<String> localIps = [];

  // Telefon tarafı
  SyncClient? client;
  Pairing? pairing;

  // Pano
  WeatherNow? weather;
  String weatherError = '';
  int timerEnd = 0; // ms; 0 = zamanlayıcı yok
  String timerLabel = '';
  Timer? _ticker;
  int _lastWeatherFetch = 0;
  SysInfo? sys;
  int _lastSysFetch = 0;
  List<CalEvent> events = [];
  String calendarError = '';
  int _lastCalFetch = 0;

  // Canlı sohbet
  LiveSession? live;
  LiveState? _lastLiveState;
  bool sleeping = false;
  bool micMuted = false;
  String? lastCrash; // önceki açılışta sesli sohbet hangi adımda çöktü

  bool get linked => isDesktop ? (host?.clientCount ?? 0) > 0 : (client?.connected ?? false);
  List<MemoryItem> get activeMemory => memory.where((m) => !m.deleted).toList();
  List<Reminder> get activeReminders {
    final list = reminders.where((r) => !r.deleted && !r.done).toList();
    list.sort((a, b) {
      if (a.due == 0 && b.due == 0) return a.updatedAt.compareTo(b.updatedAt);
      if (a.due == 0) return 1;
      if (b.due == 0) return -1;
      return a.due.compareTo(b.due);
    });
    return list;
  }

  int get _now => DateTime.now().millisecondsSinceEpoch;

  Future<void> init() async {
    await _store.init();
    settings = _store.loadSettings();
    messages = _store.loadMessages();
    memory = _store.loadMemory();
    reminders = _store.loadReminders();
    clearedBefore = _store.getInt('cleared_before');
    try {
      await _tts.setLanguage('tr-TR');
      await _tts.awaitSpeakCompletion(true);
      if (Platform.isAndroid) await _tts.setSpeechRate(0.5);
    } catch (_) {}
    if (isDesktop) {
      await _startHost();
    } else {
      pairing = _store.loadPairing();
      if (pairing != null) _startClient(pairing!);
    }
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    refreshWeather();
    _checkPreviousCrash();
    // Pencere normal kapatılırken kara kutuyu temizle (çökme sanılmasın).
    _lifecycle = AppLifecycleListener(onExitRequested: () async {
      try {
        await stopLive();
      } catch (_) {}
      CrashGuard.clear();
      CrashGuard.log('Jarvis normal şekilde kapatıldı');
      return AppExitResponse.exit;
    });
    notifyListeners();
    // Açılışta mikrofonu kendiliğinden aç (önceki açılışta çökme olduysa bu sefer açma).
    if (autoListen && lastCrash == null && liveBlocker() == null) {
      Future<void>.delayed(const Duration(milliseconds: 800), () {
        if (live == null && !sleeping) toggleLive(greet: true);
      });
    }
  }

  bool get autoListen => _store.getString('auto_listen') != '0';

  /// "Jarvis" diye seslenince cevap verme modu (bu cihaz için).
  bool get wakeMode => _store.getString('wake_mode') == '1';

  Future<void> setWakeMode(bool v) async {
    await _store.setString('wake_mode', v ? '1' : '0');
    if (live != null) {
      await stopLive();
      await toggleLive(greet: false);
    }
    notifyListeners();
  }

  Future<void> setAutoListen(bool v) async {
    await _store.setString('auto_listen', v ? '1' : '0');
    notifyListeners();
  }

  int get micMode => _store.getInt('mic_mode3');

  /// Önceki açılışta sesli sohbet çöktüyse kullanıcıya söyler ve ses profilini değiştirir.
  void _checkPreviousCrash() {
    CrashGuard.log('--- Jarvis açıldı · ${Platform.operatingSystemVersion} · '
        'mfplat.dll: ${_mfPresent() ? 'var' : 'YOK'} · profil ${micMode + 1}');
    final step = CrashGuard.pending();
    CrashGuard.clear();
    if (step == null || step.isEmpty) return;
    lastCrash = step;
    CrashGuard.log('ÖNCEKİ ÇÖKME: $step');
    var msg = 'Önceki denemede sesli sohbet "$step" aşamasında kapandı.';
    if (isDesktop) {
      final next = (micMode + 1) % micModes.length;
      _store.setInt('mic_mode3', next);
      msg += ' Bu sefer ses profili ${next + 1} ile deneyeceğim. Küreye dokunarak başlat.';
    }
    Future<void>.delayed(const Duration(seconds: 1), () => _notice(msg));
  }

  bool _mfPresent() {
    if (!Platform.isWindows) return true;
    try {
      final root = Platform.environment['WINDIR'] ?? r'C:\Windows';
      return File('$root\\System32\\mfplat.dll').existsSync();
    } catch (_) {
      return true;
    }
  }

  bool get mediaFoundationMissing => !_mfPresent();

  String diagnostics() =>
      'Jarvis tanılama\n${Platform.operatingSystemVersion}\n'
      'Media Foundation: ${_mfPresent() ? 'var' : 'YOK (Windows N sürümü olabilir)'}\n'
      'Ses profili: ${micMode + 1}\n\n${CrashGuard.readLog()}';

  AppLifecycleListener? _lifecycle;

  Future<void> setMicMode(int m) async {
    await _store.setInt('mic_mode3', m);
    notifyListeners();
  }

  void _notice(String s) => _noticeCtrl.add(s);

  String _newToken() {
    final r = Random.secure();
    return base64Url.encode(List.generate(18, (_) => r.nextInt(256)));
  }

  // ---------------- Pano: saat döngüsü, zamanlayıcı, hatırlatıcı ----------------

  void _tick() {
    final now = _now;
    var changed = false;
    if (timerEnd > 0) {
      changed = true;
      if (now >= timerEnd) {
        final label = timerLabel;
        timerEnd = 0;
        timerLabel = '';
        _alert(label.isEmpty ? 'Süre doldu!' : 'Süre doldu: $label');
      }
    }
    for (final r in List.of(reminders)) {
      if (!r.deleted && !r.done && r.due > 0 && now >= r.due) {
        _updateReminder(r.copyWith(done: true));
        _alert('Hatırlatma: ${r.text}');
        changed = true;
      }
    }
    if (now - _lastWeatherFetch > 20 * 60 * 1000) refreshWeather();
    if (isDesktop && now - _lastSysFetch > 20 * 1000) refreshSys();
    if (settings.icsUrl.isNotEmpty && now - _lastCalFetch > 15 * 60 * 1000) refreshCalendar();
    if (changed) notifyListeners();
  }

  void _alert(String text) {
    _notice(text);
    if (live == null && !sleeping) _enqueueSpeech(text);
  }

  String startTimer(int seconds, [String label = '']) {
    if (seconds <= 0) return 'Geçersiz süre.';
    timerEnd = _now + seconds * 1000;
    timerLabel = label;
    notifyListeners();
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return 'Zamanlayıcı kuruldu: ${m > 0 ? '$m dk ' : ''}${s > 0 ? '$s sn' : ''}'.trim();
  }

  void cancelTimer() {
    timerEnd = 0;
    timerLabel = '';
    notifyListeners();
  }

  String addReminder(String text, int due) {
    final t = text.trim();
    if (t.isEmpty) return '';
    reminders = [...reminders, Reminder.create(t, due)];
    _remindersChanged();
    if (due == 0) return 'Hatırlatıcı eklendi: $t';
    final d = DateTime.fromMillisecondsSinceEpoch(due);
    String two(int n) => n.toString().padLeft(2, '0');
    return 'Hatırlatıcı kuruldu: ${two(d.day)}.${two(d.month)} ${two(d.hour)}:${two(d.minute)} — $t';
  }

  Reminder? _findReminder(String id) {
    for (final r in reminders) {
      if (r.id == id) return r;
    }
    return null;
  }

  void completeReminder(String id) {
    final r = _findReminder(id);
    if (r != null) _updateReminder(r.copyWith(done: true));
  }

  void deleteReminder(String id) {
    final r = _findReminder(id);
    if (r != null) _updateReminder(r.copyWith(deleted: true));
  }

  void _updateReminder(Reminder r) {
    reminders = reminders.map((e) => e.id == r.id ? r : e).toList();
    _remindersChanged();
  }

  void _remindersChanged() {
    _store.saveReminders(reminders);
    _broadcast({'type': 'reminders', 'items': reminders.map((r) => r.toJson()).toList()});
    notifyListeners();
  }

  void _mergeReminders(Iterable<Reminder> incoming) {
    final byId = {for (final r in reminders) r.id: r};
    for (final r in incoming) {
      final cur = byId[r.id];
      if (cur == null || r.updatedAt > cur.updatedAt) byId[r.id] = r;
    }
    // çok eski tamamlanmış/silinmişleri at
    final cutoff = _now - 30 * 24 * 3600 * 1000;
    reminders =
        byId.values.where((r) => !((r.done || r.deleted) && r.updatedAt < cutoff)).toList();
  }

  /// "hh:mm" ya da dakika cinsinden zamanı mutlak ms'ye çevirir.
  int _dueFrom(Map<String, dynamic> a) {
    final mins = a['in_minutes'] ?? a['minutes'];
    if (mins != null) {
      final m = mins is num ? mins.toInt() : int.tryParse('$mins') ?? 0;
      if (m > 0) return _now + m * 60000;
    }
    final h = a['hour'];
    if (h != null) {
      final hour = h is num ? h.toInt() : int.tryParse('$h') ?? 0;
      final mv = a['minute'];
      final minute = mv is num ? mv.toInt() : int.tryParse('${mv ?? 0}') ?? 0;
      final n = DateTime.now();
      var d = DateTime(n.year, n.month, n.day, hour, minute);
      if (!d.isAfter(n)) d = d.add(const Duration(days: 1));
      return d.millisecondsSinceEpoch;
    }
    return 0;
  }

  Future<void> refreshSys() async {
    _lastSysFetch = _now;
    final s = await SystemTools.info();
    if (s != null) {
      sys = s;
      notifyListeners();
    }
  }

  Future<void> refreshCalendar() async {
    _lastCalFetch = _now;
    if (settings.icsUrl.trim().isEmpty) {
      events = [];
      notifyListeners();
      return;
    }
    try {
      events = await CalendarFeed.fetch(settings.icsUrl);
      calendarError = '';
    } catch (e) {
      calendarError = 'Takvim alınamadı';
      debugPrint('calendar: $e');
    }
    notifyListeners();
  }

  /// Şu andan itibaren yaklaşan etkinlikler.
  List<CalEvent> upcomingEvents([int days = 7]) {
    final from = DateTime.now().subtract(const Duration(hours: 1));
    final to = DateTime.now().add(Duration(days: days));
    return events.where((e) => e.start.isAfter(from) && e.start.isBefore(to)).toList();
  }

  // ---------------- Rehber + WhatsApp ----------------

  static String _normalizePhone(String p) {
    var d = p.replaceAll(RegExp(r'[^0-9]'), '');
    if (d.startsWith('00')) d = d.substring(2);
    if (d.length == 11 && d.startsWith('0')) d = '90${d.substring(1)}';
    if (d.length == 10 && d.startsWith('5')) d = '90$d';
    return d;
  }

  String saveContact(String name, String phone) {
    final n = name.trim();
    final p = _normalizePhone(phone);
    if (n.isEmpty || p.length < 8) return 'Geçerli bir ad ve telefon numarası gerekli.';
    saveSettings(settings.copyWith(contacts: {...settings.contacts, n: p}));
    return 'Rehbere eklendi: $n';
  }

  void deleteContact(String name) {
    final c = Map<String, String>.from(settings.contacts)..remove(name);
    saveSettings(settings.copyWith(contacts: c));
  }

  String? _findPhone(String to) {
    final t = to.trim();
    final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length >= 10) return _normalizePhone(t);
    final low = t.toLowerCase();
    for (final e in settings.contacts.entries) {
      if (e.key.toLowerCase() == low) return e.value;
    }
    for (final e in settings.contacts.entries) {
      final k = e.key.toLowerCase();
      if (k.contains(low) || low.contains(k)) return e.value;
    }
    return null;
  }

  Future<String> sendWhatsApp(String to, String text) async {
    final phone = _findPhone(to);
    if (phone == null) {
      return '"$to" rehberde yok. Önce numarasını söyle, rehbere kaydedeyim.';
    }
    final uri = Uri.parse('https://wa.me/$phone?text=${Uri.encodeQueryComponent(text)}');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    return ok
        ? 'WhatsApp\'ta mesaj hazır, göndermek için gönder tuşuna bas.'
        : 'WhatsApp açılamadı.';
  }

  Future<void> refreshWeather() async {
    _lastWeatherFetch = _now;
    try {
      weather = await Weather.fetch(settings.city);
      weatherError = '';
    } catch (e) {
      weatherError = 'Hava durumu alınamadı';
      debugPrint('weather: $e');
    }
    notifyListeners();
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
        'reminders': reminders.map((r) => r.toJson()).toList(),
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

  Iterable<Reminder> _parseReminders(dynamic list) => (list as List? ?? const [])
      .map((e) => Reminder.fromJson(Map<String, dynamic>.from(e as Map)));

  Future<void> _onSync(Map<String, dynamic> m, {WebSocket? from}) async {
    try {
      switch (m['type']) {
        case 'state':
          final cb = ((m['clearedBefore'] as num?) ?? 0).toInt();
          if (cb > clearedBefore) _applyClear(cb);
          final s = Settings.fromJson(Map<String, dynamic>.from(m['settings'] as Map));
          final cityChanged = s.updatedAt > settings.updatedAt && s.city != settings.city;
          if (s.updatedAt > settings.updatedAt) settings = s;
          _mergeMessages((m['messages'] as List)
              .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e as Map))));
          _mergeMemory((m['memory'] as List)
              .map((e) => MemoryItem.fromJson(Map<String, dynamic>.from(e as Map))));
          _mergeReminders(_parseReminders(m['reminders']));
          await _persistAll();
          if (isDesktop) host?.broadcast(_stateMsg(), except: from);
          if (cityChanged) refreshWeather();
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

        case 'reminders':
          _mergeReminders(_parseReminders(m['items']));
          await _store.saveReminders(reminders);
          if (isDesktop) host?.broadcast(m, except: from);
          notifyListeners();

        case 'settings':
          final s = Settings.fromJson(Map<String, dynamic>.from(m['settings'] as Map));
          if (s.updatedAt > settings.updatedAt) {
            final cityChanged = s.city != settings.city;
            settings = s;
            await _store.saveSettings(settings);
            if (isDesktop) host?.broadcast(m, except: from);
            if (cityChanged) refreshWeather();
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
          final res = await _runLocal(Map<String, dynamic>.from(m['action'] as Map));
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
    await _store.saveReminders(reminders);
    await _store.setInt('cleared_before', clearedBefore);
  }

  // ---------------- Yazılı sohbet (akışlı) ----------------

  void _addMessage(ChatMessage m) {
    _mergeMessages([m]);
    _store.saveMessages(messages);
    _broadcast({'type': 'msg', 'message': m.toJson()});
    notifyListeners();
  }

  /// Ekranda gösterilecek kısım: <action> komutlarından öncesi.
  static String _visiblePart(String s) {
    final i = s.indexOf('<action');
    var v = i >= 0 ? s.substring(0, i) : s;
    final lt = v.lastIndexOf('<');
    if (lt >= 0 && '<action'.startsWith(v.substring(lt))) v = v.substring(0, lt);
    return v;
  }

  static final _sentenceEnd = RegExp(r'[.!?…:\n]+');

  /// Tamamlanan cümleleri okuma sırasına ekler; okunan son konumu döndürür.
  int _speakSentences(String text, int from) {
    var end = from;
    for (final m in _sentenceEnd.allMatches(text, from)) {
      end = m.end;
    }
    if (end > from) _enqueueSpeech(text.substring(from, end));
    return end;
  }

  Future<void> send(String input) async {
    final text = input.trim();
    if (text.isEmpty || busy) return;
    await stopSpeaking();
    _addMessage(ChatMessage.create('user', text, deviceName));
    busy = true;
    streamingText = '';
    notifyListeners();
    final buf = StringBuffer();
    var spoken = 0;
    try {
      final history =
          messages.length > 30 ? messages.sublist(messages.length - 30) : List.of(messages);
      await for (final chunk in Llm.chatStream(settings, _systemPrompt(), history)) {
        buf.write(chunk);
        streamingText = _visiblePart(buf.toString()).trimLeft();
        if (settings.speak) spoken = _speakSentences(streamingText, spoken);
        notifyListeners();
      }
      final raw = buf.toString();
      final parsed = parseReply(raw);
      final visible = _visiblePart(raw).trimLeft();
      if (settings.speak) {
        if (spoken < visible.length) _enqueueSpeech(visible.substring(spoken));
        if (visible.trim().isEmpty && parsed.actions.isEmpty) _enqueueSpeech('Tamamdır.');
      }
      streamingText = '';
      _addMessage(ChatMessage.create(
          'assistant', parsed.text.isEmpty ? 'Tamamdır.' : parsed.text, deviceName));
      for (final a in parsed.actions) {
        final res = await _executeAction(a);
        if (res.isNotEmpty) _notice(res);
      }
    } on LlmException catch (e) {
      _notice(e.message);
    } catch (e) {
      _notice('Hata: $e');
    } finally {
      busy = false;
      streamingText = '';
      notifyListeners();
    }
  }

  // ---------------- Komutlar ----------------

  /// Komutu çalıştırır (gerekirse diğer cihaza yollar) ve sonucunu döndürür.
  Future<String> _executeAction(Map<String, dynamic> a) async {
    final type = '${a['type'] ?? ''}';
    switch (type) {
      case 'remember':
        final t = '${a['text'] ?? ''}'.trim();
        if (t.isEmpty) return '';
        addMemory(t);
        return 'Hafızaya eklendi: $t';
      case 'forget':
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
      case 'add_reminder':
        return addReminder('${a['text'] ?? ''}', _dueFrom(a));
      case 'weather':
        await refreshWeather();
        return weather?.summary ?? 'Hava durumu alınamadı.';
      case 'save_contact':
        return saveContact('${a['name'] ?? ''}', '${a['phone'] ?? ''}');
      case 'send_whatsapp':
        return sendWhatsApp('${a['to'] ?? ''}', '${a['text'] ?? ''}');
      case 'calendar_events':
        if (settings.icsUrl.isEmpty) {
          return "Takvim bağlı değil. Ayarlar'dan Google ya da Outlook takviminin iCal adresini ekle.";
        }
        await refreshCalendar();
        final up = upcomingEvents(_intOf(a['days'], 7));
        return up.isEmpty
            ? 'Yaklaşan etkinlik yok.'
            : up.take(10).map(CalendarFeed.describe).join('; ');
      case 'add_calendar_event':
        final start = DateTime.tryParse('${a['start'] ?? ''}');
        if (start == null) return 'Etkinlik zamanı anlaşılamadı.';
        return CalendarFeed.addEvent(settings.calendarProvider, '${a['title'] ?? 'Etkinlik'}',
            start, _intOf(a['duration_minutes'], 60));
    }
    const defaults = {
      'open_app': 'pc',
      'media': 'pc',
      'analyze_screen': 'pc',
      'look_camera': 'phone',
    };
    var target = '${a['device'] ?? defaults[type] ?? deviceName}';
    if (target != 'pc' && target != 'phone') target = deviceName;
    if (target == deviceName) return _runLocal(a);
    if (!linked) {
      return target == 'pc'
          ? 'Bilgisayar bağlı değil, komut gönderilemedi.'
          : 'Telefon bağlı değil, komut gönderilemedi.';
    }
    _broadcast({'type': 'action', 'action': a});
    return target == 'pc' ? 'Komut bilgisayara gönderildi.' : 'Komut telefona gönderildi.';
  }

  static int _intOf(dynamic v, int fallback) =>
      v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? fallback;

  /// Bu cihazda çalışan komutlar. Bilgisayarda alarm/zamanlayıcı panoda tutulur.
  Future<String> _runLocal(Map<String, dynamic> a) async {
    final type = '${a['type'] ?? ''}';
    switch (type) {
      case 'sys_info':
        if (!isDesktop) return 'Telefonda sistem bilgisi henüz yok.';
        await refreshSys();
        return sys?.summary ?? 'Sistem bilgisi alınamadı.';
      case 'media':
        return SystemTools.media('${a['action'] ?? 'play_pause'}', _intOf(a['steps'], 5));
      case 'play_music':
        final q = Uri.encodeQueryComponent('${a['query'] ?? ''}');
        final url = '${a['service'] ?? ''}' == 'spotify'
            ? 'https://open.spotify.com/search/$q'
            : 'https://music.youtube.com/search?q=$q';
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
        return 'Müzik açılıyor: ${a['query']}';
      case 'analyze_screen':
        return Vision.screen(settings.liveApiKey, '${a['question'] ?? ''}');
      case 'look_camera':
        return Vision.camera(settings.liveApiKey, '${a['question'] ?? ''}');
    }
    if (isDesktop && type == 'set_timer') {
      final s = a['seconds'];
      final sec = s is num ? s.toInt() : int.tryParse('$s') ?? 60;
      return startTimer(sec, '${a['label'] ?? ''}');
    }
    if (isDesktop && type == 'set_alarm') {
      return addReminder('${a['label'] ?? 'Alarm'}', _dueFrom(a));
    }
    return LocalActions.run(a);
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
          ? "Sesli sohbet için Ayarlar'dan Gemini API anahtarını ekle."
          : "Sesli sohbet Gemini ile çalışır. Ayarlar'a bir Gemini anahtarı ekle (ücretsiz).";
    }
    return null;
  }

  /// Uyku modu: dinlemeyi ve konuşmayı durdurur. Küreye dokununca uyanır.
  Future<void> toggleSleep() async {
    if (sleeping) {
      sleeping = false;
      notifyListeners();
      await toggleLive();
      return;
    }
    sleeping = true;
    await stopLive();
    await stopSpeaking();
    notifyListeners();
  }

  /// Mikrofonu açar/kapatır. Sesli sohbet kapalıysa açar.
  Future<void> toggleMic() async {
    if (live == null) {
      micMuted = false;
      await toggleLive();
      return;
    }
    micMuted = !micMuted;
    live?.micMuted = micMuted;
    if (micMuted) live?.level = 0;
    notifyListeners();
  }

  /// Küreye dokununca: sesli sohbeti başlatır / durdurur.
  Future<void> toggleLive({bool greet = true}) async {
    if (sleeping) {
      sleeping = false;
      notifyListeners();
    }
    final cur = live;
    if (cur != null) {
      final retry = cur.state == LiveState.error || cur.state == LiveState.idle;
      await stopLive();
      if (!retry) return;
    }
    final b = liveBlocker();
    if (b != null) {
      _notice(b);
      return;
    }
    CrashGuard.mark('Sesli sohbet başlatılıyor');
    await stopSpeaking();
    CrashGuard.mark('Sesli sohbet hazırlanıyor');
    final s = _createLiveSession(greet: greet);
    s.micMuted = micMuted;
    live = s;
    _lastLiveState = null;
    s.addListener(_onLiveChanged);
    notifyListeners();
    await s.start();
  }

  void _onLiveChanged() {
    final st = live?.state;
    if (st != _lastLiveState) {
      _lastLiveState = st;
      notifyListeners();
    }
  }

  Future<void> stopLive() async {
    final s = live;
    live = null;
    if (s != null) {
      s.removeListener(_onLiveChanged);
      await s.stop();
      s.dispose();
    }
    notifyListeners();
  }

  static Map<String, dynamic> _fn(
      String name, String desc, Map<String, Map<String, dynamic>> props, List<String> required) {
    return {
      'name': name,
      'description': desc,
      if (props.isNotEmpty)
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
        _fn('open_app',
            'Bilgisayarda bir uygulama açar (chrome, notepad, calc, explorer, spotify...).', {
          'name': {'type': 'STRING'},
          'device': _deviceProp,
        }, ['name']),
        _fn('set_alarm', 'Belirtilen saate alarm kurar.', {
          'hour': {'type': 'INTEGER'},
          'minute': {'type': 'INTEGER'},
          'label': {'type': 'STRING'},
          'device': _deviceProp,
        }, ['hour', 'minute']),
        _fn('set_timer', 'Geri sayım zamanlayıcısı kurar.', {
          'seconds': {'type': 'INTEGER'},
          'label': {'type': 'STRING'},
          'device': _deviceProp,
        }, ['seconds']),
        _fn('add_reminder',
            'Hatırlatıcı ekler. Zaman için ya in_minutes ya da hour/minute ver; ikisi de yoksa zamansız not olur.',
            {
              'text': {'type': 'STRING'},
              'in_minutes': {'type': 'INTEGER'},
              'hour': {'type': 'INTEGER'},
              'minute': {'type': 'INTEGER'},
            },
            ['text']),
        _fn('weather', 'Ayarlardaki şehrin güncel hava durumunu ve tahminini getirir.', {}, []),
        _fn('sys_info', 'Bilgisayarın işlemci, RAM, disk ve pil durumunu getirir.', {
          'device': _deviceProp,
        }, []),
        _fn('media',
            'Çalan müziği/videoyu kontrol eder: play_pause, next, previous, stop, volume_up, volume_down, mute.',
            {
              'action': {
                'type': 'STRING',
                'enum': ['play_pause', 'next', 'previous', 'stop', 'volume_up', 'volume_down', 'mute']
              },
              'steps': {'type': 'INTEGER', 'description': 'Ses için adım sayısı (her adım ~%2)'},
              'device': _deviceProp,
            },
            ['action']),
        _fn('play_music', 'YouTube Music ya da Spotify\'da şarkı/sanatçı arayıp açar.', {
          'query': {'type': 'STRING'},
          'service': {
            'type': 'STRING',
            'enum': ['youtube', 'spotify']
          },
          'device': _deviceProp,
        }, ['query']),
        _fn('analyze_screen',
            'Bilgisayarın ekran görüntüsünü alıp yorumlar (ekranda ne var, bu hata ne vb.).', {
          'question': {'type': 'STRING', 'description': 'Kullanıcının ekranla ilgili sorusu'},
          'device': _deviceProp,
        }, []),
        _fn('look_camera',
            'Telefon kamerasıyla fotoğraf çekip yorumlar (kullanıcı kameraya bir şey gösterdiğinde).', {
          'question': {'type': 'STRING'},
          'device': _deviceProp,
        }, []),
        _fn('save_contact', 'Rehbere kişi kaydeder (WhatsApp için).', {
          'name': {'type': 'STRING'},
          'phone': {'type': 'STRING'},
        }, ['name', 'phone']),
        _fn('send_whatsapp',
            'WhatsApp mesajını hazırlayıp açar. "to" rehberdeki ad ya da telefon numarası olabilir.', {
          'to': {'type': 'STRING'},
          'text': {'type': 'STRING'},
        }, ['to', 'text']),
        _fn('calendar_events', 'Takvimdeki yaklaşan etkinlikleri listeler.', {
          'days': {'type': 'INTEGER', 'description': 'Kaç gün ileriye bakılsın (varsayılan 7)'},
        }, []),
        _fn('add_calendar_event',
            'Takvime etkinlik ekler. start ISO biçiminde yerel saat olmalı (örn. 2026-12-09T14:00:00).', {
          'title': {'type': 'STRING'},
          'start': {'type': 'STRING'},
          'duration_minutes': {'type': 'INTEGER'},
        }, ['title', 'start']),
        _fn('remember', 'Kullanıcı hakkında kalıcı bir bilgiyi hafızaya kaydeder.', {
          'text': {'type': 'STRING'},
        }, ['text']),
        _fn('forget', 'Hafızadan bir bilgiyi siler.', {
          'text': {'type': 'STRING', 'description': 'Silinecek bilginin geçtiği kelime(ler)'},
        }, ['text']),
      ];

  static const _fallbackLiveModels = [
    'gemini-3.8-live',
    'gemini-3.1-flash-live-preview',
    'gemini-2.5-flash-native-audio-preview-12-2025',
  ];

  List<String> _liveModelChain() {
    final out = <String>[settings.liveModel];
    for (final m in _fallbackLiveModels) {
      if (!out.contains(m)) out.add(m);
    }
    return out;
  }

  String _greetingPrompt() {
    final name = settings.userName.trim();
    return '(Sistem notu, kullanıcı söylemedi: Kullanıcı seninle sesli sohbeti şimdi açtı. '
        'Onu tek kısa cümleyle Türkçe selamla, örneğin "Merhaba${name.isNotEmpty ? ' $name' : ''}, ben Jarvis. '
        'Nasıl yardımcı olabilirim?" Bu notu asla tekrar etme veya ondan bahsetme.)';
  }

  LiveSession _createLiveSession({bool greet = true}) {
    return LiveSession(
      greeting: greet ? _greetingPrompt() : '',
      apiKey: settings.liveApiKey,
      models: _liveModelChain(),
      onModelWorked: (m) {
        if (m != settings.liveModel) {
          _notice('Canlı model $m olarak değiştirildi (öncekinin kotası yoktu).');
          saveSettings(settings.copyWith(liveModel: m));
        }
      },
      voice: settings.voice,
      systemPrompt: _systemPrompt(live: true),
      functionDeclarations: _liveFunctions(),
      bargeIn: bargeIn,
      micMode: micMode,
      wakeMode: wakeMode,
      onTool: (name, args) => _executeAction({...args, 'type': name}),
      onTurn: (user, jarvis) {
        if (user.isNotEmpty) _addMessage(ChatMessage.create('user', user, deviceName));
        if (jarvis.isNotEmpty) _addMessage(ChatMessage.create('assistant', jarvis, deviceName));
      },
    );
  }

  // ---------------- Sistem talimatı ----------------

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
    final rem = activeReminders.map((r) {
      if (r.due == 0) return '- ${r.text}';
      final d = DateTime.fromMillisecondsSinceEpoch(r.due);
      String two(int n) => n.toString().padLeft(2, '0');
      return '- ${two(d.day)}.${two(d.month)} ${two(d.hour)}:${two(d.minute)} ${r.text}';
    }).join('\n');
    final base = '''
Sen JARVIS'sin: kullanıcının kişisel yapay zeka asistanı. Kısa, net, samimi ve hafif esprili konuş. Cevapların sesli okunacağı için markdown, emoji ve uzun listelerden kaçın.
DİL KURALI: Her seferinde kullanıcının son mesajı hangi dildeyse o dilde cevap ver. Türkçe konuşursa Türkçe, İngilizce konuşursa ("hi", "hello", "what's up" gibi) İngilizce, başka bir dilde konuşursa o dilde. Kullanıcı dil değiştirirse sen de hemen değiştir. Emin olamazsan Türkçe konuş.
${name.isNotEmpty ? 'Kullanıcının adı: $name.' : ''}
Şu an: ${_fmtNow()}. Kullanıcının şehri: ${settings.city}.
${weather != null ? 'Hava: ${weather!.summary}' : ''}
Çalıştığın cihaz: ${isDesktop ? 'bilgisayar (pc)' : 'telefon (phone)'}. ${linked ? 'Diğer cihaz ($other) bağlı, ona da komut gönderebilirsin.' : 'Diğer cihaz şu an bağlı değil.'}

Kullanıcı hakkında bildiklerin:
${mem.isEmpty ? '(henüz bir şey yok)' : mem}

Açık hatırlatıcılar:
${rem.isEmpty ? '(yok)' : rem}
${events.isEmpty ? '' : 'Takvimdeki yaklaşan etkinlikler:\n${upcomingEvents().take(8).map(CalendarFeed.describe).join('\n')}\n'}${settings.contacts.isEmpty ? '' : 'Rehberdeki kişiler: ${settings.contacts.keys.join(', ')}\n'}''';
    if (live) {
      final recent = messages.length > 12 ? messages.sublist(messages.length - 12) : messages;
      final hist = recent.map((m) => '${m.isUser ? 'Kullanıcı' : 'Jarvis'}: ${m.text}').join('\n');
      return '''
$base
${hist.isEmpty ? '' : 'Son konuşmalarınız (bağlam için):\n$hist\n'}
${wakeMode ? 'BEKLEME MODU: Ortamdaki konuşmaları duyabilirsin. SADECE kullanıcı sana "Jarvis" diye hitap ettiğinde ya da açıkça sana bir şey sorduğunda cevap ver; diğer konuşmalarda, gürültüde ve müzikte tamamen sessiz kal. Cevap verdikten sonra kullanıcı aynı konuşmaya devam ederse "Jarvis" demesine gerek yok.\n' : ''}Bu bir sesli sohbet. Doğal ve akıcı konuş, cümlelerin kısa olsun. Bir iş yapman gerekiyorsa sana verilen araçları (fonksiyonları) çağır; güncel bilgi gerekiyorsa Google aramasını kullan. Kullanıcı hakkında kalıcı bir bilgi öğrenirsen remember aracıyla kaydet.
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
- {"type":"set_alarm","hour":7,"minute":30,"label":"...","device":"pc|phone"}
- {"type":"set_timer","seconds":300,"label":"...","device":"pc|phone"}
- {"type":"add_reminder","text":"...","in_minutes":30}  ya da  {"type":"add_reminder","text":"...","hour":18,"minute":0}
- {"type":"sys_info"}  (bilgisayarın işlemci/RAM/disk/pil durumu)
- {"type":"media","action":"play_pause|next|previous|stop|volume_up|volume_down|mute","steps":5}
- {"type":"play_music","query":"...","service":"youtube|spotify"}
- {"type":"analyze_screen","question":"..."}  (bilgisayar ekranını görüp yorumlar)
- {"type":"look_camera","question":"..."}  (telefon kamerasıyla bakar)
- {"type":"save_contact","name":"...","phone":"..."}
- {"type":"send_whatsapp","to":"rehberdeki ad ya da numara","text":"..."}
- {"type":"calendar_events","days":7}
- {"type":"add_calendar_event","title":"...","start":"2026-12-09T14:00:00","duration_minutes":60}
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
    final cityChanged = s.city != settings.city;
    final calChanged = s.icsUrl != settings.icsUrl;
    settings = s.copyWith(updatedAt: _now);
    await _store.saveSettings(settings);
    _broadcast({'type': 'settings', 'settings': settings.toJson()});
    if (cityChanged) refreshWeather();
    if (calChanged) refreshCalendar();
    notifyListeners();
  }

  Future<void> clearHistory() async {
    final now = _now;
    _applyClear(now);
    await _persistAll();
    _broadcast({'type': 'clear', 'before': now});
    notifyListeners();
  }

  // ---------------- Ses (yazılı sohbette sesli okuma) ----------------

  final List<String> _speechQueue = [];
  bool _speaking = false;
  int _speechGen = 0;

  void _enqueueSpeech(String text) {
    final clean = text.replaceAll(RegExp(r'[*#_`>]'), '').trim();
    if (clean.isEmpty) return;
    _speechQueue.add(clean);
    if (!_speaking) _drainSpeech();
  }

  bool _ttsActive = false; // okuma motoru konuşmaya başladı mı (durdurulacak bir şey var mı)

  Future<void> _drainSpeech() async {
    _speaking = true;
    final gen = _speechGen;
    while (_speechQueue.isNotEmpty && gen == _speechGen) {
      final t = _speechQueue.removeAt(0);
      try {
        _ttsActive = true;
        await _tts.speak(t);
      } catch (_) {}
    }
    if (gen == _speechGen) {
      _speaking = false;
      _ttsActive = false;
    }
  }

  Future<void> speak(String text) async {
    if (settings.speak) _enqueueSpeech(text);
  }

  /// Okumayı keser. Windows'ta konuşmayan okuma motorunu durdurmak uygulamayı çökertiyor,
  /// bu yüzden sadece gerçekten okuma yapılıyorsa durdururuz.
  Future<void> stopSpeaking() async {
    _speechGen++;
    _speechQueue.clear();
    _speaking = false;
    if (!_ttsActive) return;
    _ttsActive = false;
    CrashGuard.log('Sesli okuma durduruluyor');
    try {
      await _tts.stop();
    } catch (_) {}
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _ticker?.cancel();
    super.dispose();
  }
}
