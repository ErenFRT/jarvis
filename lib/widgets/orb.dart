import 'dart:math';

import 'package:flutter/material.dart';

import '../live.dart';

const jarvisCyanColor = Color(0xFF00D4C0);
const jarvisOrange = Color(0xFFFF6600);

Color orbColor(LiveState? st) {
  switch (st) {
    case LiveState.speaking:
      return jarvisCyanColor;
    case LiveState.listening:
      return const Color(0xFF00FF88);
    case LiveState.connecting:
      return const Color(0xFFFF9900);
    case LiveState.error:
      return Colors.redAccent;
    default:
      return const Color(0xFF0A8A80);
  }
}

String orbStatus(LiveState? st) {
  switch (st) {
    case LiveState.connecting:
      return 'BAĞLANIYOR';
    case LiveState.listening:
      return 'DİNLİYORUM';
    case LiveState.speaking:
      return 'KONUŞUYOR';
    case LiveState.error:
      return 'HATA · TEKRAR DENEMEK İÇİN DOKUN';
    default:
      return 'KONUŞMAK İÇİN DOKUN';
  }
}

/// Jarvis küresi: dönen halkalar + sese göre büyüyen parlak çekirdek.
class JarvisOrb extends StatefulWidget {
  final LiveSession? session;
  final VoidCallback onTap;
  final double size;
  final bool sleeping;
  final bool muted;

  const JarvisOrb({
    super.key,
    required this.session,
    required this.onTap,
    required this.size,
    this.sleeping = false,
    this.muted = false,
  });

  @override
  State<JarvisOrb> createState() => _JarvisOrbState();
}

class _JarvisOrbState extends State<JarvisOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _ac =
      AnimationController(vsync: this, duration: const Duration(seconds: 14))..repeat();

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: s == null ? _ac : Listenable.merge([_ac, s]),
          builder: (context, _) {
            final st = s?.state;
            final active = s != null && st != LiveState.error && st != LiveState.idle;
            var color = orbColor(st);
            if (widget.sleeping) color = const Color(0xFF1E3A38);
            if (widget.muted && st == LiveState.listening) color = const Color(0xFF8A94A6);
            return SizedBox(
              width: widget.size,
              height: widget.size,
              child: CustomPaint(
                painter: _OrbPainter(
                  t: _ac.value,
                  level: s?.level ?? 0,
                  color: color,
                  active: active && !widget.sleeping,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _OrbPainter extends CustomPainter {
  final double t;
  final double level;
  final Color color;
  final bool active;

  _OrbPainter({required this.t, required this.level, required this.color, required this.active});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final double breathe = active ? 0.0 : 0.03 * sin(t * 2 * pi * 4);

    // Dış parıltı
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [color.withAlpha(active ? 110 : 60), color.withAlpha(0)],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );

    // Dönen halkalar
    for (var i = 0; i < 3; i++) {
      final rr = r * (0.58 + 0.11 * i);
      final dir = i.isEven ? 1.0 : -1.0;
      final speed = active ? (1.6 + i * 0.6) : (0.6 + i * 0.2);
      final start = t * 2 * pi * speed * dir + i * 1.3;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3.2 - i * 0.8
        ..color = color.withAlpha(230 - i * 55);
      final rect = Rect.fromCircle(center: c, radius: rr);
      canvas.drawArc(rect, start, pi * 0.85, false, paint);
      canvas.drawArc(rect, start + pi, pi * 0.45, false, paint);
    }

    // Turuncu vurgu yayı (Iron Man hissi)
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 0.86),
      -t * 2 * pi * (active ? 1.2 : 0.4),
      pi * 0.35,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2.4
        ..color = jarvisOrange.withAlpha(active ? 220 : 110),
    );

    // İnce dış çember (HUD hissi)
    canvas.drawCircle(
      c,
      r * 0.94,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = color.withAlpha(70),
    );

    // Çekirdek
    final coreR = r * (0.30 + breathe + 0.16 * level.clamp(0.0, 1.0));
    canvas.drawCircle(
      c,
      coreR * 1.7,
      Paint()
        ..shader = RadialGradient(
          colors: [Colors.white, color, color.withAlpha(0)],
          stops: const [0.0, 0.42, 1.0],
        ).createShader(Rect.fromCircle(center: c, radius: coreR * 1.7)),
    );
  }

  @override
  bool shouldRepaint(covariant _OrbPainter old) =>
      old.t != t || old.level != level || old.color != color || old.active != active;
}
