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

/// Kullanıcının kendi API anahtarıyla yapay zekaya bağlanır.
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

  static Future<String> chat(Settings s, String system, List<ChatMessage> history) async {
    final key = s.apiKey.trim();
    if (key.isEmpty) {
      throw LlmException("API anahtarı girilmemiş. Ayarlar'dan ekle.");
    }
    final turns = _turns(history);
    final model = modelFor(s);
    const timeout = Duration(seconds: 60);

    try {
      switch (s.provider) {
        case 'openai':
          final r = await http
              .post(
                Uri.parse('https://api.openai.com/v1/chat/completions'),
                headers: {
                  'Content-Type': 'application/json',
                  'Authorization': 'Bearer $key',
                },
                body: jsonEncode({
                  'model': model,
                  'messages': [
                    {'role': 'system', 'content': system},
                    ...turns.map((t) => {'role': t.role, 'content': t.text}),
                  ],
                }),
              )
              .timeout(timeout);
          final j = _check(r);
          return (j['choices'][0]['message']['content'] as String).trim();

        case 'anthropic':
          final r = await http
              .post(
                Uri.parse('https://api.anthropic.com/v1/messages'),
                headers: {
                  'content-type': 'application/json',
                  'x-api-key': key,
                  'anthropic-version': '2023-06-01',
                },
                body: jsonEncode({
                  'model': model,
                  'max_tokens': 1024,
                  'system': system,
                  'messages': turns.map((t) => {'role': t.role, 'content': t.text}).toList(),
                }),
              )
              .timeout(timeout);
          final j = _check(r);
          final blocks = (j['content'] as List).where((b) => b['type'] == 'text');
          return blocks.map((b) => b['text'] as String).join('\n').trim();

        default: // gemini
          final r = await http
              .post(
                Uri.parse(
                    'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent'),
                headers: {
                  'Content-Type': 'application/json',
                  'x-goog-api-key': key,
                },
                body: jsonEncode({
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
                }),
              )
              .timeout(timeout);
          final j = _check(r);
          final parts = j['candidates'][0]['content']['parts'] as List;
          return parts.map((p) => (p['text'] ?? '') as String).join('\n').trim();
      }
    } on LlmException {
      rethrow;
    } catch (e) {
      throw LlmException('Yapay zekaya ulaşılamadı: $e');
    }
  }

  static dynamic _check(http.Response r) {
    final body = utf8.decode(r.bodyBytes);
    if (r.statusCode >= 200 && r.statusCode < 300) return jsonDecode(body);
    var msg = body;
    try {
      final j = jsonDecode(body);
      msg = (j['error']['message'] ?? body).toString();
    } catch (_) {}
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw LlmException('API anahtarı geçersiz veya yetkisiz (${r.statusCode}). $msg');
    }
    if (r.statusCode == 404) {
      throw LlmException(
          "Model bulunamadı veya artık kullanılamıyor (404). Ayarlar'da model alanını boş bırak ya da güncel bir model yaz. $msg");
    }
    if (r.statusCode == 429) {
      throw LlmException('Kota/limit doldu (429). Biraz bekleyip tekrar dene. $msg');
    }
    throw LlmException('API hatası (${r.statusCode}): $msg');
  }
}
