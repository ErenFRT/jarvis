import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../controller.dart';

/// Telefon: bilgisayardaki eşleşme QR'ını okur.
class ScanScreen extends StatefulWidget {
  final JarvisController c;
  const ScanScreen({super.key, required this.c});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  bool _busy = false;

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy) return;
    String? raw;
    for (final b in capture.barcodes) {
      if (b.rawValue != null) {
        raw = b.rawValue;
        break;
      }
    }
    if (raw == null) return;
    _busy = true;
    final err = await widget.c.pairWithQr(raw);
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop();
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(err)));
    await Future<void>.delayed(const Duration(seconds: 2));
    _busy = false;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bilgisayarı eşleştir'),
        actions: [
          if (c.pairing != null)
            TextButton(
              onPressed: () async {
                await c.unpair();
                if (context.mounted) Navigator.of(context).pop();
              },
              child: const Text('Eşleşmeyi kaldır'),
            ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(onDetect: _onDetect),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: double.infinity,
              color: const Color(0xCC000000),
              padding: const EdgeInsets.all(20),
              child: const Text(
                'Bilgisayardaki Jarvis\'te sağ üstteki QR simgesine bas ve "2. Eşleştir" kodunu okut. '
                'Telefon ve bilgisayar aynı Wi-Fi ağında olmalı.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
