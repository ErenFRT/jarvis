import 'package:flutter/material.dart';

import '../controller.dart';
import '../live.dart';

/// Gerçek zamanlı sesli sohbet ekranı (Jarvis küresi).
class LiveScreen extends StatefulWidget {
  final JarvisController c;
  const LiveScreen({super.key, required this.c});

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  late LiveSession _s;

  @override
  void initState() {
    super.initState();
    widget.c.stopSpeaking();
    _s = widget.c.createLiveSession();
    _s.start();
  }

  @override
  void dispose() {
    _s.dispose();
    super.dispose();
  }

  void _restart() {
    _s.dispose();
    setState(() {
      _s = widget.c.createLiveSession();
    });
    _s.start();
  }

  String _status(LiveState st) {
    switch (st) {
      case LiveState.idle:
        return 'Durduruldu';
      case LiveState.connecting:
        return 'Bağlanıyor…';
      case LiveState.listening:
        return 'Dinliyorum';
      case LiveState.speaking:
        return 'Konuşuyor';
      case LiveState.error:
        return 'Hata';
    }
  }

  Color _color(LiveState st) {
    switch (st) {
      case LiveState.speaking:
        return const Color(0xFF00D1FF);
      case LiveState.listening:
        return const Color(0xFF3DDC97);
      case LiveState.error:
        return Colors.redAccent;
      default:
        return Colors.blueGrey;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF03060C),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('JARVIS · Canlı', style: TextStyle(letterSpacing: 3)),
      ),
      body: ListenableBuilder(
        listenable: _s,
        builder: (context, _) {
          final color = _color(_s.state);
          final size = 170 + 90 * _s.level;
          return SafeArea(
            child: Column(
              children: [
                const Spacer(),
                Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(colors: [
                        color.withAlpha(230),
                        color.withAlpha(60),
                        Colors.transparent,
                      ], stops: const [0.15, 0.6, 1.0]),
                      boxShadow: [
                        BoxShadow(
                          color: color.withAlpha(120),
                          blurRadius: 40 + 60 * _s.level,
                          spreadRadius: 4 + 20 * _s.level,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                Text(_status(_s.state),
                    style: TextStyle(fontSize: 18, color: color, letterSpacing: 2)),
                if (_s.lastLatencyMs != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Yanıt süresi: ${(_s.lastLatencyMs! / 1000).toStringAsFixed(1)} sn',
                      style: const TextStyle(color: Colors.white38, fontSize: 12),
                    ),
                  ),
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    children: [
                      if (_s.state == LiveState.error)
                        Text(_s.error,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.redAccent)),
                      if (_s.userText.isNotEmpty)
                        Text(_s.userText,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white60, fontSize: 15)),
                      const SizedBox(height: 10),
                      if (_s.jarvisText.isNotEmpty)
                        Text(_s.jarvisText,
                            textAlign: TextAlign.center,
                            maxLines: 6,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 17)),
                    ],
                  ),
                ),
                const Spacer(),
                if (!widget.c.bargeIn)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('Jarvis konuşurken mikrofon kapalı (Ayarlar\'dan değiştirebilirsin).',
                        style: TextStyle(color: Colors.white38, fontSize: 12)),
                  ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 28),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_s.state == LiveState.error || _s.state == LiveState.idle) ...[
                        FilledButton.icon(
                          onPressed: _restart,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Tekrar dene'),
                        ),
                        const SizedBox(width: 16),
                      ],
                      FloatingActionButton.large(
                        heroTag: 'live_stop',
                        backgroundColor: Colors.redAccent,
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Icon(Icons.call_end, size: 40),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
