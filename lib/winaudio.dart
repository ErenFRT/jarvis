// Windows'un kendi ses sistemi (winmm.dll) ile doğrudan PCM çalma ve mikrofon kaydı.
// Harici bir ses paketi gerektirmez; her Windows sürümünde bulunur.
import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

@Packed(1)
final class _WaveFormatEx extends Struct {
  @Uint16()
  external int wFormatTag;
  @Uint16()
  external int nChannels;
  @Uint32()
  external int nSamplesPerSec;
  @Uint32()
  external int nAvgBytesPerSec;
  @Uint16()
  external int nBlockAlign;
  @Uint16()
  external int wBitsPerSample;
  @Uint16()
  external int cbSize;
}

final class _WaveHdr extends Struct {
  external Pointer<Uint8> lpData;
  @Uint32()
  external int dwBufferLength;
  @Uint32()
  external int dwBytesRecorded;
  @IntPtr()
  external int dwUser;
  @Uint32()
  external int dwFlags;
  @Uint32()
  external int dwLoops;
  external Pointer<Void> lpNext;
  @IntPtr()
  external int reserved;
}

typedef _OpenC = Uint32 Function(
    Pointer<IntPtr>, Uint32, Pointer<_WaveFormatEx>, IntPtr, IntPtr, Uint32);
typedef _OpenD = int Function(Pointer<IntPtr>, int, Pointer<_WaveFormatEx>, int, int, int);
typedef _HdrC = Uint32 Function(IntPtr, Pointer<_WaveHdr>, Uint32);
typedef _HdrD = int Function(int, Pointer<_WaveHdr>, int);
typedef _HC = Uint32 Function(IntPtr);
typedef _HD = int Function(int);

const _waveMapper = 0xFFFFFFFF;
const _whdrDone = 0x1;

class _WinMM {
  static final _WinMM instance = _WinMM._();
  late final DynamicLibrary _lib = DynamicLibrary.open('winmm.dll');

  late final outOpen = _lib.lookupFunction<_OpenC, _OpenD>('waveOutOpen');
  late final outPrepare = _lib.lookupFunction<_HdrC, _HdrD>('waveOutPrepareHeader');
  late final outUnprepare = _lib.lookupFunction<_HdrC, _HdrD>('waveOutUnprepareHeader');
  late final outWrite = _lib.lookupFunction<_HdrC, _HdrD>('waveOutWrite');
  late final outReset = _lib.lookupFunction<_HC, _HD>('waveOutReset');
  late final outClose = _lib.lookupFunction<_HC, _HD>('waveOutClose');

  late final inOpen = _lib.lookupFunction<_OpenC, _OpenD>('waveInOpen');
  late final inPrepare = _lib.lookupFunction<_HdrC, _HdrD>('waveInPrepareHeader');
  late final inUnprepare = _lib.lookupFunction<_HdrC, _HdrD>('waveInUnprepareHeader');
  late final inAdd = _lib.lookupFunction<_HdrC, _HdrD>('waveInAddBuffer');
  late final inStart = _lib.lookupFunction<_HC, _HD>('waveInStart');
  late final inReset = _lib.lookupFunction<_HC, _HD>('waveInReset');
  late final inClose = _lib.lookupFunction<_HC, _HD>('waveInClose');

  _WinMM._();
}

Pointer<_WaveFormatEx> _format(int rate) {
  final f = calloc<_WaveFormatEx>();
  f.ref
    ..wFormatTag = 1 // PCM
    ..nChannels = 1
    ..nSamplesPerSec = rate
    ..wBitsPerSample = 16
    ..nBlockAlign = 2
    ..nAvgBytesPerSec = rate * 2
    ..cbSize = 0;
  return f;
}

/// 16 bit mono PCM akışını hoparlörden çalar.
class WinPcmPlayer {
  final int sampleRate;
  int _h = 0;
  final List<Pointer<_WaveHdr>> _pending = [];
  Timer? _gc;

  WinPcmPlayer(this.sampleRate);

  /// Başarısızsa hata kodunu döndürür, başarılıysa 0.
  int open() {
    final mm = _WinMM.instance;
    final ph = calloc<IntPtr>();
    final fmt = _format(sampleRate);
    try {
      final r = mm.outOpen(ph, _waveMapper, fmt, 0, 0, 0);
      if (r != 0) return r;
      _h = ph.value;
    } finally {
      calloc.free(ph);
      calloc.free(fmt);
    }
    _gc = Timer.periodic(const Duration(milliseconds: 60), (_) => _collect());
    return 0;
  }

  void write(Uint8List pcm) {
    if (_h == 0 || pcm.isEmpty) return;
    final mm = _WinMM.instance;
    final data = calloc<Uint8>(pcm.length);
    data.asTypedList(pcm.length).setAll(0, pcm);
    final hdr = calloc<_WaveHdr>();
    hdr.ref
      ..lpData = data
      ..dwBufferLength = pcm.length
      ..dwFlags = 0;
    mm.outPrepare(_h, hdr, sizeOf<_WaveHdr>());
    mm.outWrite(_h, hdr, sizeOf<_WaveHdr>());
    _pending.add(hdr);
  }

  void _collect() {
    if (_h == 0) return;
    final mm = _WinMM.instance;
    _pending.removeWhere((hdr) {
      if (hdr.ref.dwFlags & _whdrDone == 0) return false;
      mm.outUnprepare(_h, hdr, sizeOf<_WaveHdr>());
      calloc.free(hdr.ref.lpData);
      calloc.free(hdr);
      return true;
    });
  }

  /// Çalmakta olanı hemen keser (söz kesme).
  void flush() {
    if (_h == 0) return;
    _WinMM.instance.outReset(_h);
    _collect();
  }

  void close() {
    _gc?.cancel();
    _gc = null;
    if (_h == 0) return;
    final mm = _WinMM.instance;
    mm.outReset(_h);
    _collect();
    mm.outClose(_h);
    _h = 0;
  }
}

/// Mikrofondan 16 bit mono PCM alır.
class WinPcmRecorder {
  int _h = 0;
  final List<Pointer<_WaveHdr>> _queue = [];
  Timer? _poll;

  /// Başarısızsa hata kodunu döndürür, başarılıysa 0.
  int start(int rate, void Function(Uint8List data) onData) {
    final mm = _WinMM.instance;
    final ph = calloc<IntPtr>();
    final fmt = _format(rate);
    try {
      final r = mm.inOpen(ph, _waveMapper, fmt, 0, 0, 0);
      if (r != 0) return r;
      _h = ph.value;
    } finally {
      calloc.free(ph);
      calloc.free(fmt);
    }
    final bytes = (rate * 2) ~/ 10; // 100 ms'lik tamponlar
    for (var i = 0; i < 8; i++) {
      final hdr = calloc<_WaveHdr>();
      hdr.ref
        ..lpData = calloc<Uint8>(bytes)
        ..dwBufferLength = bytes
        ..dwFlags = 0;
      mm.inPrepare(_h, hdr, sizeOf<_WaveHdr>());
      mm.inAdd(_h, hdr, sizeOf<_WaveHdr>());
      _queue.add(hdr);
    }
    final r = mm.inStart(_h);
    if (r != 0) {
      stop();
      return r;
    }
    _poll = Timer.periodic(const Duration(milliseconds: 25), (_) {
      if (_h == 0) return;
      while (_queue.isNotEmpty && (_queue.first.ref.dwFlags & _whdrDone) != 0) {
        final hdr = _queue.removeAt(0);
        final n = hdr.ref.dwBytesRecorded;
        if (n > 0) {
          onData(Uint8List.fromList(hdr.ref.lpData.asTypedList(n)));
        }
        mm.inUnprepare(_h, hdr, sizeOf<_WaveHdr>());
        hdr.ref
          ..dwFlags = 0
          ..dwBytesRecorded = 0;
        mm.inPrepare(_h, hdr, sizeOf<_WaveHdr>());
        mm.inAdd(_h, hdr, sizeOf<_WaveHdr>());
        _queue.add(hdr);
      }
    });
    return 0;
  }

  void stop() {
    _poll?.cancel();
    _poll = null;
    if (_h == 0) return;
    final mm = _WinMM.instance;
    mm.inReset(_h);
    for (final hdr in _queue) {
      mm.inUnprepare(_h, hdr, sizeOf<_WaveHdr>());
      calloc.free(hdr.ref.lpData);
      calloc.free(hdr);
    }
    _queue.clear();
    mm.inClose(_h);
    _h = 0;
  }
}
