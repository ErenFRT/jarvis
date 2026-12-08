import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

class LlmException implements Exception {
  final String message;
  LlmException(this.message);

  @override
  String toString() => message;
}

class _Turn {
  final String role; // 'user' | 'assistant'
  String text;
  _Turn(this.role, this.text);
}

/// Kullanıcının kendi API anahtarıyla yapay zekaya bağlanır. Cevaplar akış (stream) halinde gelir.
class Llm {
  static const providers = {
    'gemini': 'Google Gemini',
    'openai': 'OpenAI (ChatGPT)',
    'anthropic': 'Anthropic Claude',
  };

  static const defaultModels = {
    'gemini': 'gemini-3.5-flash-lite',
    'openai': 'gpt-5.4-mini',
    'anthropic': 'claude-sonnet-5-5',
  };

  static const keyUrls = {
    'gemini': 'https://aistudio.google.com/apikey',
    'openai': 'https://platform.openai.com/api-keys',
    'anthropic': 'https://console.anthropic.com/settings/keys',
  };

  static String modelFor(Settings s) =>
      s.model.trim().isNotEmpty ? s.model.trim() : (defaultModels[s.provider] ?? '');

  /// Sıra kullanıcıyla başlamalı ve roller dönüşümlü olmalı (Gemini/Claude bunu ister).
  static List<_Turn> _turns(List<ChatMessage> history) {
    final out = <_Turn>[];
    for (final m in history) {
      final role = m.isUser ? 'user' : 'assistant';
      if (out.isEmpty && role != 'user') continue;
      if (out.isNotEmpty && out.last.role == role) {
        out.last.text = '${out.last.text}\n\n${m.text}';
      } else {
        out.add(_Turn(role, m.text));
      }
    }
    return out;
  }

  static http.Request _request(Settings s, String system, List<_Turn> turns) {
    final key = s.apiKey.trim();
    final model = modelFor(s);
    switch (s.provider) {
      case 'openai':
        return http.Request('POST', Uri.parse('https://api.openai.com/v1/chat/completions'))
          ..headers.addAll({'Content-Type': 'application/json', 'Authorization': 'Bearer $key'})
          ..body = jsonEncode({
            'model': model,
            'stream': true,
            'messages': [
              {'role': 'system', 'content': system},
              ...turns.map((t) => {'role': t.role, 'content': t.text}),
            ],
          });
      case 'anthropic':
        return http.Request('POST', Uri.parse('https://api.anthropic.com/v1/messages'))
          ..headers.addAll({
            'content-type': 'application/json',
            'x-api-key': key,
            'anthropic-version': '2023-06-01',
          })
          ..body = jsonEncode({
            'model': model,
            'max_tokens': 1024,
            'stream': true,
            'system': system,
            'messages': turns.map((t) => {'role': t.role, 'content': t.text}).toList(),
          });
      default: // gemini
        return http.Request(
            'POST',
            Uri.parse(
                'https://generativelanguage.googleapis.com/v1beta/models/$model:streamGenerateContent?alt=sse'))
          ..headers.addAll({'Content-Type': 'application/json', 'x-goog-api-key': key})
          ..body = jsonEncode({
            'systemInstruction': {
              'parts': [
                {'text': system}
              ]
            },
            'contents': turns
                .map((t) => {
                      'role': t.role == 'user' ? 'user' : 'model',
                      'parts': [
                        {'text': t.text}
                      ],
                    })
                .toList(),
          });
    }
  }

  static String? _deltaText(String provider, dynamic j) {
    if (j is! Map) return null;
    switch (provider) {
      case 'openai':
        final choices = j['choices'];
        if (choices is List && choices.isNotEmpty) {
          final d = choices.first['delta'];
          if (d is Map && d['content'] is String) return d['content'] as String;
        }
        return null;
      case 'anthropic':
        if (j['type'] == 'error') {
          throw LlmException('API hatası: ${j['error']?['message'] ?? j}');
        }
        if (j['type'] == 'content_block_delta') {
          final d = j['delta'];
          if (d is Map && d['type'] == 'text_delta') return d['text'] as String?;
        }
        return null;
      default:
        final cands = j['candidates'];
        if (cands is List && cands.isNotEmpty) {
          final parts = cands.first['content']?['parts'];
          if (parts is List) {
            return parts
                .where((p) => p is Map && p['thought'] != true && p['text'] is String)
                .map((p) => p['text'] as String)
                .join();
          }
        }
        return null;
    }
  }

  /// Cevabı parça parça (kelime kelime) döndürür.
  static Stream<String> chatStream(
      Settings s, String system, List<ChatMessage> history) async* {
    if (s.apiKey.trim().isEmpty) {
      throw LlmException("API anahtarı girilmemiş. Ayarlar'dan ekle.");
    }
    final client = http.Client();
    try {
      final res = await client
          .send(_request(s, system, _turns(history)))
          .timeout(const Duration(seconds: 60));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final body = await res.stream.bytesToString();
        _throwFor(res.statusCode, body);
      }
      final lines = res.stream.transform(utf8.decoder).transform(const LineSplitter());
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data.isEmpty || data == '[DONE]') continue;
        dynamic j;
        try {
          j = jsonDecode(data);
        } catch (_) {
          continue;
        }
        final t = _deltaText(s.provider, j);
        if (t != null && t.isNotEmpty) yield t;
      }
    } on LlmException {
      rethrow;
    } catch (e) {
      throw LlmException('Yapay zekaya ulaşılamadı: $e');
    } finally {
      client.close();
    }
  }

  static Never _throwFor(int status, String body) {
    var msg = body;
    try {
      final j = jsonDecode(body);
      final e = j is List && j.isNotEmpty ? j.first['error'] : j['error'];
      msg = (e?['message'] ?? body).toString();
    } catch (_) {}
    if (status == 401 || status == 403) {
      throw LlmException('API anahtarı geçersiz veya yetkisiz ($status). $msg');
    }
    if (status == 404) {
      throw LlmException(
          "Model bulunamadı veya artık kullanılamıyor (404). Ayarlar'da model alanını boş bırak ya da güncel bir model yaz. $msg");
    }
    if (status == 429) {
      throw LlmException('Kota/limit doldu (429). Biraz bekleyip tekrar dene. $msg');
    }
    throw LlmException('API hatası ($status): $msg');
  }
}
