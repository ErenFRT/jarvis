import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'system.dart';

/// Görüntüyü Gemini'ye sorup cevabı metin olarak döndürür.
class Vision {
  static const model = 'gemini-3.5-flash-lite';

  static Future<String> ask(String apiKey, Uint8List bytes, String mime, String question) async {
    if (apiKey.trim().isEmpty) return 'Görüntü yorumlamak için Gemini API anahtarı gerekli.';
    try {
      final r = await http
          .post(
            Uri.parse(
                'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent'),
            headers: {'Content-Type': 'application/json', 'x-goog-api-key': apiKey.trim()},
            body: jsonEncode({
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {
                      'inlineData': {'mimeType': mime, 'data': base64Encode(bytes)}
                    },
                    {
                      'text': '${question.trim().isEmpty ? 'Bu görüntüde ne var? Kısaca anlat.' : question}\n'
                          'Türkçe, kısa ve sesli okunacak şekilde cevap ver (markdown kullanma).'
                    },
                  ],
                }
              ],
            }),
          )
          .timeout(const Duration(seconds: 60));
      final body = utf8.decode(r.bodyBytes);
      if (r.statusCode >= 300) return 'Görüntü yorumlanamadı (${r.statusCode}).';
      final j = jsonDecode(body);
      final parts = j['candidates'][0]['content']['parts'] as List;
      return parts.map((p) => (p['text'] ?? '') as String).join('\n').trim();
    } catch (e) {
      return 'Görüntü yorumlanamadı: $e';
    }
  }

  /// Bilgisayar ekranını yorumlar.
  static Future<String> screen(String apiKey, String question) async {
    if (!Platform.isWindows) return 'Ekran yorumlama şimdilik Windows bilgisayarda çalışıyor.';
    final f = await SystemTools.screenshot();
    if (f == null) return 'Ekran görüntüsü alınamadı.';
    try {
      final bytes = await f.readAsBytes();
      return await ask(apiKey, bytes, 'image/jpeg', question);
    } finally {
      try {
        f.deleteSync();
      } catch (_) {}
    }
  }

  /// Telefon kamerasıyla fotoğraf çekip yorumlar.
  static Future<String> camera(String apiKey, String question) async {
    if (!Platform.isAndroid) return 'Kamera şimdilik telefonda çalışıyor.';
    try {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 1280,
        imageQuality: 80,
      );
      if (photo == null) return 'Fotoğraf çekilmedi.';
      final bytes = await photo.readAsBytes();
      return await ask(apiKey, bytes, 'image/jpeg', question);
    } catch (e) {
      return 'Kamera açılamadı (kamera izni gerekebilir: QR okutma ekranını bir kez açıp izin ver). $e';
    }
  }
}
