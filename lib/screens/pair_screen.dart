import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../controller.dart';

/// Bilgisayar: telefonun okutacağı QR kodları gösterir.
class PairScreen extends StatelessWidget {
  final JarvisController c;
  const PairScreen({super.key, required this.c});

  Widget _qr(String data, String title, String subtitle) {
    return Column(
      children: [
        Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        SizedBox(
          width: 240,
          child: Text(subtitle,
              textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
        ),
        const SizedBox(height: 12),
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(12),
          child: QrImageView(data: data, size: 220, backgroundColor: Colors.white),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Telefonu eşleştir')),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) => Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Wrap(
                  spacing: 48,
                  runSpacing: 32,
                  alignment: WrapAlignment.center,
                  children: [
                    _qr(releasesUrl, '1. Uygulamayı indir',
                        'Telefonunda Jarvis yoksa bu kodu kamerayla okut ve APK\'yı kur.'),
                    _qr(c.pairPayload(), '2. Eşleştir',
                        'Telefondaki Jarvis\'te sağ üstteki QR simgesine bas ve bu kodu okut.'),
                  ],
                ),
                const SizedBox(height: 28),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle,
                        size: 10, color: c.linked ? Colors.greenAccent : Colors.grey),
                    const SizedBox(width: 6),
                    Text('Bağlı telefon: ${c.host?.clientCount ?? 0}'),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  c.localIps.isEmpty
                      ? 'Ağ bağlantısı bulunamadı.'
                      : 'Adres: ${c.localIps.join(', ')}  ·  Port $syncPort',
                  style: const TextStyle(color: Colors.white54),
                ),
                const SizedBox(height: 16),
                const SizedBox(
                  width: 480,
                  child: Text(
                    'İki cihaz aynı Wi-Fi ağında olmalı. Windows güvenlik duvarı izin sorarsa "Erişime izin ver"e bas. '
                    'Eşleştikten sonra API anahtarın, sohbetlerin ve Jarvis\'in hafızası telefona da geçer.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: c.refreshIps,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Adresi yenile'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Yeni kod oluşturulsun mu?'),
                            content: const Text(
                                'Daha önce eşleşen telefonların bağlantısı kesilir, tekrar QR okutmaları gerekir.'),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Vazgeç')),
                              FilledButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Yeni kod')),
                            ],
                          ),
                        );
                        if (ok == true) await c.regenerateToken();
                      },
                      icon: const Icon(Icons.key),
                      label: const Text('Yeni kod oluştur'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
