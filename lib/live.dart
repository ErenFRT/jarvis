import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_recorder/flutter_recorder.dart' as fr;
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:record/record.dart';

import 'winaudio.dart';

enum LiveState { idle, connecting, listening, speaking, error }

/// Yerel ses bileşenleri (mikrofon/hoparlör) uygulamayı çökertirse, hangi adımda
/// çöktüğünü bir sonraki açılışta bilmek için adımları diske yazar.
class CrashGuard {
  static String get _dir => Directory.systemTemp.path;
  static File get _f => File('$_dir${Platform.pathSeparator}jarvis_live_step.txt');
  static File get _log => File('$_dir${Platform.pathSeparator}jarvis_log.txt');

  static void mark(String step) {
    try {
      _f.writeAsStringSync(step, flush: true);
    } catch (_) {}
    log(step);
  }

  /// Tanılama günlüğüne satır ekler (her satır hemen diske yazılır).
  static void log(String line) {
    try {
      final n = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final ts = '${two(n.hour)}:${two(n.minute)}:${two(n.second)}.${n.millisecond.toString().padLeft(3, '0')}';
      final f = _log;
      if (f.existsSync() && f.lengthSync() > 64 * 1024) {
        final lines = f.readAsLinesSync();
        f.writeAsStringSync('${lines.skip(lines.length - 200).join('\n')}\n', flush: true);
      }
      f.writeAsStringSync('$ts  $line\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  static String readLog() {
    try {
      return _log.existsSync() ? _log.readAsStringSync() : '';
    } catch (_) {
      return '';
    }
  }

  static void clear() {
    try {
      if (_f.existsSync()) _f.deleteSync();
    } catch (_) {}
  }

  static String? pending() {
    try {
      return _f.existsSync() ? _f.readAsStringSync().trim() : null;
    } catch (_) {
      return null;
    }
  }
}

/// Bilgisayar ses profilleri (mikrofon + hoparlör):
/// 0 = miniaudio mikrofon 16 kHz, hoparlör varsayılan
/// 1 = miniaudio mikrofon 48 kHz stereo (+ kendi dönüşümümüz), hoparlör güvenli mod
/// 2 = Windows Media Foundation mikrofon 16 kHz, hoparlör güvenli mod
/// Telefonda her zaman Android kaydedici (yankı engellemeli) kullanılır.
const micModes = [
  (engine: 'winmm', rate: 16000, ch: 1, safePlay: false),
  (engine: 'miniaudio', rate: 16000, ch: 1, safePlay: false),
  (engine: 'mf', rate: 16000, ch: 1, safePlay: true),
];

typedef LiveToolHandler = Future<String> Function(String name, Map<String, dynamic> args);

const _liveEndpoint =
    'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent';

/// Gemini Live ile gerçek zamanlı sesli sohbet.
/// Mikrofon 16 kHz PCM olarak gönderilir, Jarvis'in sesi 24 kHz PCM olarak çalınır.
class LiveSession extends ChangeNotifier {
  final String apiKey;
  /// Denenecek canlı modeller (sırayla). Kota/erişim hatasında bir sonrakine geçilir.
  final List<String> models;
  int _modelIdx = 0;
  String get model => models[_modelIdx];

  /// Bir model çalıştığında çağrılır (ayarlara kaydetmek için).
  final void Function(String model)? onModelWorked;
  final String voice;
  final String systemPrompt;
  final List<Map<String, dynamic>> functionDeclarations;
  final LiveToolHandler onTool;
  final void Function(String userText, String jarvisText) onTurn;

  /// true: Jarvis konuşurken sözünü kesebilirsin (yankı engelleme gerekir).
  /// false: Jarvis konuşurken mikrofon gönderilmez (hoparlörlü bilgisayarda daha güvenli).
  final bool bargeIn;
  final int micMode;

  /// Bekleme modu: sadece "Jarvis" diye seslenilince cevap verir, sessizlikte ses gönderilmez.
  final bool wakeMode;
  final List<Uint8List> _preroll = [];
  int _gateUntil = 0;

  /// Bağlanınca Jarvis'e söyletilecek ilk selam talimatı (boşsa selam yok).
  final String greeting;
  bool _greeted = false;

  /// Mikrofon kapalıyken ses gönderilmez (oturum açık kalır).
  bool micMuted = false;

  LiveSession({
    required this.apiKey,
    required this.models,
    this.onModelWorked,
    required this.voice,
    required this.systemPrompt,
    required this.functionDeclarations,
    required this.onTool,
    required this.onTurn,
    required this.bargeIn,
    this.micMode = 0,
    this.wakeMode = false,
    this.greeting = '',
  });

  LiveState state = LiveState.idle;
  String error = '';
  String userText = '';
  String jarvisText = '';
  double level = 0; // küre animasyonu için 0..1

  /// Son turda: kullanıcı sustuktan sonra Jarvis'in sesi gelene kadar geçen süre (ms).
  int? lastLatencyMs;
  int _lastVoiceAt = 0;
  bool _awaitingFirstAudio = true;

  AudioRecorder? _rec; // sadece gerektiğinde oluşturulur
  StreamSubscription<fr.AudioDataContainer>? _frSub;
  bool _frStarted = false;
  WebSocket? _ws;
  StreamSubscription<Uint8List>? _micSub;
  Timer? _ticker;
  AudioSource? _src;
  SoundHandle? _handle;
  int _speakingUntil = 0;
  String? _resumeHandle;
  bool _setupDone = false;
  bool _closing = false;
  bool _reconnecting = false;
  bool _turnFresh = true;
  bool _disposed = false;

  void _set(LiveState s) {
    if (state == s) return;
    state = s;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  int get _now => DateTime.now().millisecondsSinceEpoch;

  Future<void> start() async {
    _closing = false;
    error = '';
    _set(LiveState.connecting);
    if (_useWinmm) {
      CrashGuard.mark('Hoparlör (Windows ses sistemi) açılırken');
      try {
        final p = WinPcmPlayer(24000);
        final r = p.open();
        if (r != 0) {
          await _fail('Hoparlör açılamadı (winmm hata $r).');
          return;
        }
        _winOut = p;
        CrashGuard.log('Hoparlör hazır (winmm)');
      } catch (e) {
        await _fail('Hoparlör açılamadı: $e');
        return;
      }
    }
    try {
      if (!_useWinmm) CrashGuard.mark('Ses motoru yükleniyor (SoLoud, profil ${micMode + 1})');
      if (!_useWinmm && !SoLoud.instance.isInitialized) {
        CrashGuard.mark('Hoparlör (ses çıkışı) başlatılırken (profil ${micMode + 1})');
        if (_safePlay) {
          await SoLoud.instance.init(sampleRate: 48000, bufferSize: 4096, lowLatency: false);
        } else {
          await SoLoud.instance.init();
        }
        CrashGuard.log('Hoparlör hazır');
      }
    } catch (e) {
      await _fail('Ses çıkışı başlatılamadı: $e');
      return;
    }
    if (Platform.isAndroid) {
      try {
        final r = _rec ??= AudioRecorder();
        if (!await r.hasPermission()) {
          await _fail('Mikrofon izni verilmedi.');
          return;
        }
      } catch (e) {
        await _fail('Mikrofona erişilemedi: $e');
        return;
      }
    }
    try {
      await _connect();
    } catch (e) {
      await _fail('Gemini\'ye bağlanılamadı: $e');
      return;
    }
    try {
      await _startMic();
    } catch (e) {
      await _fail('Mikrofon başlatılamadı: $e');
      return;
    }
    _ticker = Timer.periodic(const Duration(milliseconds: 120), (_) => _tick());
  }

  void _tick() {
    if (_closing) return;
    if (state == LiveState.speaking && _now > _speakingUntil + 200) {
      _set(LiveState.listening);
    }
    if (level > 0.01) {
      level *= 0.7;
      _notify();
    }
  }

  // ---------------- WebSocket ----------------

  Future<void> _connect() async {
    _setupDone = false;
    final url = '$_liveEndpoint?key=${Uri.encodeQueryComponent(apiKey)}';
    final ws = await WebSocket.connect(url).timeout(const Duration(seconds: 12));
    _ws = ws;
    ws.listen(
      _onData,
      onDone: () => _onClosed(ws),
      onError: (_) {},
      cancelOnError: false,
    );
    final setup = <String, dynamic>{
      'model': model.startsWith('models/') ? model : 'models/$model',
      'generationConfig': {
        'responseModalities': ['AUDIO'],
        'speechConfig': {
          'voiceConfig': {
            'prebuiltVoiceConfig': {'voiceName': voice}
          }
        },
      },
      'systemInstruction': {
        'parts': [
          {'text': systemPrompt}
        ]
      },
      'tools': [
        {'functionDeclarations': functionDeclarations},
        {'googleSearch': <String, dynamic>{}},
      ],
      'realtimeInputConfig': {
        'automaticActivityDetection': {
          'startOfSpeechSensitivity': 'START_SENSITIVITY_HIGH',
          'endOfSpeechSensitivity': 'END_SENSITIVITY_HIGH',
          'prefixPaddingMs': 100,
          'silenceDurationMs': 500,
        },
      },
      'inputAudioTranscription': <String, dynamic>{},
      'outputAudioTranscription': <String, dynamic>{},
      'sessionResumption':
          _resumeHandle == null ? <String, dynamic>{} : {'handle': _resumeHandle},
      'contextWindowCompression': {'slidingWindow': <String, dynamic>{}},
      if (wakeMode) 'proactivity': {'proactiveAudio': true},
    };
    ws.add(jsonEncode({'setup': setup}));
  }

  void _onClosed(WebSocket ws) {
    if (!identical(ws, _ws) || _closing) return;
    CrashGuard.log('Gemini bağlantısı kapandı: ${ws.closeCode} ${ws.closeReason ?? ''}');
    if (!_setupDone) {
      final reason = (ws.closeReason ?? '').trim();
      final low = reason.toLowerCase();
      final modelProblem = low.contains('quota') ||
          low.contains('exceeded') ||
          low.contains('exhausted') ||
          low.contains('not found') ||
          low.contains('not supported') ||
          low.contains('unsupported') ||
          low.contains('is not available') ||
          low.contains('invalid argument') ||
          low.contains('unknown name');
      if (modelProblem && _modelIdx + 1 < models.length) {
        final old = model;
        _modelIdx++;
        CrashGuard.log('Model geçişi: $old → $model ($reason)');
        _switchModel();
        return;
      }
      _fail(reason.isEmpty
          ? 'Bağlantı reddedildi. Gemini anahtarını ve model adını kontrol et.'
          : low.contains('quota') || low.contains('exceeded')
              ? 'Gemini kotası doldu (denenen modeller: ${models.take(_modelIdx + 1).join(', ')}). '
                  'Kota Türkiye saatiyle 11:00\'de sıfırlanır ya da AI Studio\'da faturalandırmayı açabilirsin.'
              : 'Gemini: $reason');
    } else {
      _reconnect();
    }
  }

  /// Başka bir modelle yeniden bağlanır (mikrofon ve hoparlör açık kalır).
  Future<void> _switchModel() async {
    _ws = null;
    _setupDone = false;
    _resumeHandle = null;
    _greeted = false;
    try {
      await _connect();
    } catch (e) {
      await _fail('Gemini\'ye bağlanılamadı: $e');
    }
  }

  /// Oturum süresi dolarken (goAway) ya da bağlantı koparsa kaldığı yerden devam eder.
  Future<void> _reconnect() async {
    if (_closing || _reconnecting) return;
    _reconnecting = true;
    final old = _ws;
    _ws = null;
    _setupDone = false;
    _set(LiveState.connecting);
    try {
      await old?.close();
    } catch (_) {}
    try {
      await _connect();
    } catch (e) {
      await _fail('Bağlantı koptu: $e');
    }
    _reconnecting = false;
  }

  void _send(Map<String, dynamic> m) {
    try {
      _ws?.add(jsonEncode(m));
    } catch (_) {}
  }

  void _onData(dynamic data) {
    Map<String, dynamic> m;
    try {
      final s = data is String ? data : utf8.decode(data as List<int>);
      m = Map<String, dynamic>.from(jsonDecode(s) as Map);
    } catch (_) {
      return;
    }

    if (m.containsKey('setupComplete')) {
      CrashGuard.log('Gemini bağlantısı hazır ($model)');
      onModelWorked?.call(model);
      _setupDone = true;
      _set(LiveState.listening);
      if (!_greeted && greeting.isNotEmpty) {
        _greeted = true;
        _send({
          'realtimeInput': {'text': greeting}
        });
      }
    }

    final sc = m['serverContent'];
    if (sc is Map) _onServerContent(Map<String, dynamic>.from(sc));

    final tc = m['toolCall'];
    if (tc is Map) _onToolCall(Map<String, dynamic>.from(tc));

    final ru = m['sessionResumptionUpdate'];
    if (ru is Map && ru['resumable'] == true) {
      final h = '${ru['newHandle'] ?? ''}';
      if (h.isNotEmpty) _resumeHandle = h;
    }

    if (m.containsKey('goAway')) _reconnect();
  }

  void _onServerContent(Map<String, dynamic> sc) {
    if (sc['interrupted'] == true) _stopPlayback();

    void startTurnIfNeeded() {
      if (_turnFresh) {
        _turnFresh = false;
        userText = '';
        jarvisText = '';
      }
    }

    final it = sc['inputTranscription'];
    if (it is Map && it['text'] is String) {
      startTurnIfNeeded();
      userText += it['text'] as String;
      _notify();
    }
    final ot = sc['outputTranscription'];
    if (ot is Map && ot['text'] is String) {
      startTurnIfNeeded();
      jarvisText += ot['text'] as String;
      _notify();
    }

    final mt = sc['modelTurn'];
    if (mt is Map) {
      final parts = mt['parts'];
      if (parts is List) {
        for (final p in parts) {
          if (p is! Map) continue;
          final inl = p['inlineData'];
          if (inl is Map && inl['data'] is String) {
            _play(base64Decode(inl['data'] as String));
          }
        }
      }
    }

    if (sc['turnComplete'] == true) {
      final u = userText.trim();
      final j = jarvisText.trim();
      if (u.isNotEmpty || j.isNotEmpty) onTurn(u, j);
      _turnFresh = true;
    }
  }

  Future<void> _onToolCall(Map<String, dynamic> tc) async {
    final calls = tc['functionCalls'];
    if (calls is! List) return;
    final responses = <Map<String, dynamic>>[];
    for (final c in calls) {
      if (c is! Map) continue;
      final name = '${c['name'] ?? ''}';
      final args =
          c['args'] is Map ? Map<String, dynamic>.from(c['args'] as Map) : <String, dynamic>{};
      String result;
      try {
        result = await onTool(name, args);
      } catch (e) {
        result = 'Hata: $e';
      }
      responses.add({
        'id': c['id'],
        'name': name,
        'response': {'result': result},
      });
    }
    _send({
      'toolResponse': {'functionResponses': responses}
    });
  }

  // ---------------- Mikrofon ----------------

  WinPcmPlayer? _winOut;
  WinPcmRecorder? _winIn;

  /// Windows'ta varsayılan: harici paket yok, doğrudan winmm.dll.
  bool get _useWinmm =>
      Platform.isWindows && micModes[micMode.clamp(0, micModes.length - 1)].engine == 'winmm';

  bool get _safePlay =>
      !Platform.isAndroid && micModes[micMode.clamp(0, micModes.length - 1)].safePlay;

  bool _micOk = false;
  bool _playedOnce = false;
  Uint8List _carry = Uint8List(0);

  Future<void> _startMic() async {
    if (Platform.isAndroid) {
      CrashGuard.mark('Mikrofon başlatılırken (telefon)');
      final r = _rec ??= AudioRecorder();
      final stream = await r.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceCommunication,
          audioManagerMode: AudioManagerMode.modeInCommunication,
          speakerphone: true,
        ),
      ));
      _micSub = stream.listen((raw) => _onMic(raw, 16000, 1));
      return;
    }

    final mode = micModes[micMode.clamp(0, micModes.length - 1)];
    CrashGuard.mark('Mikrofon başlatılırken (profil ${micMode + 1})');
    if (mode.engine == 'winmm') {
      final rec = WinPcmRecorder();
      final r = rec.start(16000, (b) => _onMic(b, 16000, 1));
      if (r != 0) throw Exception('winmm mikrofon hata kodu $r');
      _winIn = rec;
    } else if (mode.engine == 'miniaudio') {
      final rec = fr.Recorder.instance;
      await rec.init(
        format: fr.PCMFormat.s16le,
        sampleRate: mode.rate,
        channels: mode.ch == 1 ? fr.RecorderChannels.mono : fr.RecorderChannels.stereo,
      );
      _frStarted = true;
      rec.start();
      _frSub = rec.uint8ListStream.listen((d) => _onMic(d.rawData, mode.rate, mode.ch));
      rec.startStreamingData();
    } else {
      final r = _rec ??= AudioRecorder();
      final stream = await r.startStream(RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: mode.rate,
        numChannels: mode.ch,
      ));
      _micSub = stream.listen((raw) => _onMic(raw, mode.rate, mode.ch));
    }
    CrashGuard.mark('Mikrofondan ilk ses beklenirken (profil ${micMode + 1})');
  }

  void _onMic(Uint8List raw, int rate, int ch) {
    if (!_micOk) {
      _micOk = true;
      CrashGuard.mark('Mikrofon çalışıyor; sohbet sırasında (profil ${micMode + 1})');
    }
    final chunk = (rate == 16000 && ch == 1) ? raw : _toMono16k(raw, rate, ch);
    if (_ws == null || !_setupDone || chunk.isEmpty || micMuted) return;
    final speaking = _now < _speakingUntil + 300;
    if (!speaking) {
      final l = _rms(chunk);
      if (l > 0.12) {
        _lastVoiceAt = _now;
        _awaitingFirstAudio = true;
      }
      if (l > level) {
        level = l;
        _notify();
      }
    }
    if (speaking && !bargeIn) return;
    // Ses kapısı: sadece konuşma varken gönder (öncesindeki ~0,5 sn ile birlikte).
    // Sessizlikte Google'a ses gitmez, kota korunur.
    final loud = _rms(chunk) > 0.04;
    if (loud) {
      if (_now > _gateUntil) {
        for (final p in _preroll) {
          _sendAudio(p);
        }
        _preroll.clear();
      }
      _gateUntil = _now + 1800;
      _gateOpen = true;
    }
    if (_now > _gateUntil) {
      if (_gateOpen) {
        // Konuşma bitti: Gemini'ye mikrofon akışının durduğunu bildir.
        _gateOpen = false;
        _send({
          'realtimeInput': {'audioStreamEnd': true}
        });
      }
      _preroll.add(chunk);
      while (_preroll.length > 6) {
        _preroll.removeAt(0);
      }
      return;
    }
    _sendAudio(chunk);
  }

  bool _gateOpen = false;

  void _sendAudio(Uint8List chunk) {
    _send({
      'realtimeInput': {
        'audio': {'data': base64Encode(chunk), 'mimeType': 'audio/pcm;rate=16000'}
      }
    });
  }

  // ---------------- Hoparlör ----------------

  Future<void> _play(Uint8List pcm) async {
    if (_closing || pcm.isEmpty) return;
    if (_awaitingFirstAudio && _lastVoiceAt > 0) {
      _awaitingFirstAudio = false;
      final lat = _now - _lastVoiceAt;
      if (lat > 0 && lat < 30000) lastLatencyMs = lat;
    }
    final ms = pcm.length ~/ 48; // 24 kHz * 2 bayt = 48 bayt/ms
    _speakingUntil = max(_speakingUntil, _now) + ms;
    final l = _rms(pcm);
    if (l > level) level = l;
    _set(LiveState.speaking);
    _notify();
    final wo = _winOut;
    if (wo != null) {
      if (!_playedOnce) {
        _playedOnce = true;
        CrashGuard.mark("Jarvis'in sesi çalıyor; sohbet sırasında (winmm)");
      }
      wo.write(pcm);
      return;
    }
    try {
      var src = _src;
      if (src == null) {
        if (!_playedOnce) CrashGuard.mark("Jarvis'in sesi çalınmaya başlarken");
        src = SoLoud.instance.setBufferStream(
          sampleRate: 24000,
          channels: Channels.mono,
          format: BufferType.s16le,
          bufferingType: _safePlay ? BufferingType.preserved : BufferingType.released,
          bufferingTimeNeeds: _safePlay ? 0.3 : 0.1,
        );
        _src = src;
        SoLoud.instance.addAudioDataStream(src, pcm);
        _handle = SoLoud.instance.play(src);
        if (!_playedOnce) {
          _playedOnce = true;
          CrashGuard.mark("Jarvis'in sesi çalıyor; sohbet sırasında (profil ${micMode + 1})");
        }
      } else {
        SoLoud.instance.addAudioDataStream(src, pcm);
      }
    } catch (e) {
      debugPrint('live play error: $e');
    }
  }

  Future<void> _stopPlayback() async {
    final s = _src;
    final h = _handle;
    _src = null;
    _handle = null;
    _speakingUntil = 0;
    _winOut?.flush();
    try {
      if (h != null) await SoLoud.instance.stop(h);
    } catch (_) {}
    try {
      if (s != null) await SoLoud.instance.disposeSource(s);
    } catch (_) {}
  }

  /// Çok kanallı / yüksek örnekleme hızlı PCM'i 16 kHz monoya çevirir.
  Uint8List _toMono16k(Uint8List input, int rate, int ch) {
    final frameBytes = 2 * ch;
    Uint8List b;
    if (_carry.isNotEmpty) {
      b = Uint8List(_carry.length + input.length)
        ..setAll(0, _carry)
        ..setAll(_carry.length, input);
    } else {
      b = input;
    }
    final frames = b.length ~/ frameBytes;
    final used = frames * frameBytes;
    _carry = used < b.length ? Uint8List.fromList(b.sublist(used)) : Uint8List(0);
    if (frames == 0) return Uint8List(0);
    final inBd = ByteData.sublistView(b, 0, used);
    final ratio = rate / 16000;
    final outN = (frames / ratio).floor();
    final out = ByteData(outN * 2);
    for (var i = 0; i < outN; i++) {
      final start = (i * ratio).floor();
      final end = min(frames, max(start + 1, ((i + 1) * ratio).floor()));
      var sum = 0;
      var cnt = 0;
      for (var f = start; f < end; f++) {
        for (var c = 0; c < ch; c++) {
          sum += inBd.getInt16((f * ch + c) * 2, Endian.little);
          cnt++;
        }
      }
      out.setInt16(i * 2, cnt == 0 ? 0 : sum ~/ cnt, Endian.little);
    }
    return out.buffer.asUint8List();
  }

  double _rms(Uint8List b) {
    final n = b.length ~/ 2;
    if (n == 0) return 0;
    final bd = ByteData.sublistView(b);
    double sum = 0;
    var count = 0;
    for (var i = 0; i < n; i += 4) {
      final s = bd.getInt16(i * 2, Endian.little) / 32768.0;
      sum += s * s;
      count++;
    }
    return min(1.0, sqrt(sum / max(count, 1)) * 5);
  }

  // ---------------- Kapatma ----------------

  Future<void> _cleanup() async {
    _closing = true;
    _ticker?.cancel();
    _ticker = null;
    await _micSub?.cancel();
    _micSub = null;
    try {
      await _rec?.stop();
    } catch (_) {}
    try {
      _winIn?.stop();
    } catch (_) {}
    _winIn = null;
    await _frSub?.cancel();
    _frSub = null;
    if (_frStarted) {
      _frStarted = false;
      try {
        fr.Recorder.instance.stopStreamingData();
        fr.Recorder.instance.deinit();
      } catch (_) {}
    }
    await _stopPlayback();
    try {
      _winOut?.close();
    } catch (_) {}
    _winOut = null;
    final ws = _ws;
    _ws = null;
    try {
      await ws?.close();
    } catch (_) {}
    level = 0;
  }

  Future<void> _fail(String msg) async {
    error = msg;
    CrashGuard.log('HATA: $msg');
    await _cleanup();
    CrashGuard.clear();
    state = LiveState.error;
    _notify();
  }

  Future<void> stop() async {
    await _cleanup();
    CrashGuard.clear();
    CrashGuard.log('Sesli sohbet normal şekilde kapatıldı');
    state = LiveState.idle;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _cleanup().whenComplete(() {
      try {
        _rec?.dispose();
      } catch (_) {}
    });
    super.dispose();
  }
}
