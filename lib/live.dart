import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:record/record.dart';

enum LiveState { idle, connecting, listening, speaking, error }

typedef LiveToolHandler = Future<String> Function(String name, Map<String, dynamic> args);

const _liveEndpoint =
    'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent';

/// Gemini Live ile gerçek zamanlı sesli sohbet.
/// Mikrofon 16 kHz PCM olarak gönderilir, Jarvis'in sesi 24 kHz PCM olarak çalınır.
class LiveSession extends ChangeNotifier {
  final String apiKey;
  final String model;
  final String voice;
  final String systemPrompt;
  final List<Map<String, dynamic>> functionDeclarations;
  final LiveToolHandler onTool;
  final void Function(String userText, String jarvisText) onTurn;

  /// true: Jarvis konuşurken sözünü kesebilirsin (yankı engelleme gerekir).
  /// false: Jarvis konuşurken mikrofon gönderilmez (hoparlörlü bilgisayarda daha güvenli).
  final bool bargeIn;

  LiveSession({
    required this.apiKey,
    required this.model,
    required this.voice,
    required this.systemPrompt,
    required this.functionDeclarations,
    required this.onTool,
    required this.onTurn,
    required this.bargeIn,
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

  final AudioRecorder _rec = AudioRecorder();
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
    try {
      if (!SoLoud.instance.isInitialized) {
        await SoLoud.instance.init();
      }
    } catch (e) {
      await _fail('Ses çıkışı başlatılamadı: $e');
      return;
    }
    try {
      if (!await _rec.hasPermission()) {
        await _fail('Mikrofon izni verilmedi.');
        return;
      }
    } catch (e) {
      await _fail('Mikrofona erişilemedi: $e');
      return;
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
    };
    ws.add(jsonEncode({'setup': setup}));
  }

  void _onClosed(WebSocket ws) {
    if (!identical(ws, _ws) || _closing) return;
    if (!_setupDone) {
      final reason = (ws.closeReason ?? '').trim();
      _fail(reason.isEmpty
          ? 'Bağlantı reddedildi. Gemini anahtarını ve model adını kontrol et.'
          : 'Gemini: $reason');
    } else {
      _reconnect();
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
      _setupDone = true;
      _set(LiveState.listening);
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

  Future<void> _startMic() async {
    final stream = await _rec.startStream(const RecordConfig(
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
    _micSub = stream.listen((chunk) {
      if (_ws == null || !_setupDone || chunk.isEmpty) return;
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
      _send({
        'realtimeInput': {
          'audio': {'data': base64Encode(chunk), 'mimeType': 'audio/pcm;rate=16000'}
        }
      });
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
    try {
      var src = _src;
      if (src == null) {
        src = SoLoud.instance.setBufferStream(
          sampleRate: 24000,
          channels: Channels.mono,
          format: BufferType.s16le,
          bufferingType: BufferingType.released,
          bufferingTimeNeeds: 0.1,
        );
        _src = src;
        SoLoud.instance.addAudioDataStream(src, pcm);
        _handle = SoLoud.instance.play(src);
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
    try {
      if (h != null) await SoLoud.instance.stop(h);
    } catch (_) {}
    try {
      if (s != null) await SoLoud.instance.disposeSource(s);
    } catch (_) {}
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
      await _rec.stop();
    } catch (_) {}
    await _stopPlayback();
    final ws = _ws;
    _ws = null;
    try {
      await ws?.close();
    } catch (_) {}
    level = 0;
  }

  Future<void> _fail(String msg) async {
    error = msg;
    await _cleanup();
    state = LiveState.error;
    _notify();
  }

  Future<void> stop() async {
    await _cleanup();
    state = LiveState.idle;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _cleanup().whenComplete(() {
      try {
        _rec.dispose();
      } catch (_) {}
    });
    super.dispose();
  }
}
