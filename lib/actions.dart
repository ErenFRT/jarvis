import 'dart:convert';
import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:url_launcher/url_launcher.dart';

class ParsedReply {
  final String text;
  final List<Map<String, dynamic>> actions;
  ParsedReply(this.text, this.actions);
}

final _actionRe = RegExp(r'<action>([\s\S]*?)</action>');

/// Yapay zekanın cevabındaki <action>{...}</action> komutlarını ayıklar.
ParsedReply parseReply(String raw) {
  final actions = <Map<String, dynamic>>[];
  for (final m in _actionRe.allMatches(raw)) {
    try {
      final j = jsonDecode(m.group(1)!.trim());
      if (j is Map) actions.add(Map<String, dynamic>.from(j));
    } catch (_) {}
  }
  final text = raw.replaceAll(_actionRe, '').trim();
  return ParsedReply(text, actions);
}

int _int(dynamic v, [int fallback = 0]) {
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? fallback;
}

/// Bu cihazda çalıştırılabilen komutlar.
class LocalActions {
  static Future<String> run(Map<String, dynamic> a) async {
    final type = '${a['type'] ?? ''}';
    try {
      switch (type) {
        case 'open_url':
          final url = '${a['url'] ?? ''}';
          final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
          return ok ? 'Açıldı: $url' : 'Açılamadı: $url';

        case 'search':
          final query = '${a['query'] ?? ''}';
          final q = Uri.encodeQueryComponent(query);
          await launchUrl(Uri.parse('https://www.google.com/search?q=$q'),
              mode: LaunchMode.externalApplication);
          return 'Arandı: $query';

        case 'open_app':
          final name = '${a['name'] ?? ''}'.trim();
          if (name.isEmpty) return 'Uygulama adı yok.';
          if (Platform.isWindows) {
            await Process.start('cmd', ['/c', 'start', '', name]);
            return '$name açılıyor';
          }
          if (Platform.isMacOS) {
            await Process.start('open', ['-a', name]);
            return '$name açılıyor';
          }
          return 'Bu cihazda uygulama açma henüz desteklenmiyor.';

        case 'set_alarm':
          if (!Platform.isAndroid) return 'Alarm sadece telefonda kurulabilir.';
          final h = _int(a['hour']);
          final m = _int(a['minute']);
          await AndroidIntent(
            action: 'android.intent.action.SET_ALARM',
            arguments: <String, dynamic>{
              'android.intent.extra.alarm.HOUR': h,
              'android.intent.extra.alarm.MINUTES': m,
              'android.intent.extra.alarm.MESSAGE': '${a['label'] ?? 'Jarvis'}',
              'android.intent.extra.alarm.SKIP_UI': true,
            },
          ).launch();
          return 'Alarm kuruldu: ${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';

        case 'set_timer':
          if (!Platform.isAndroid) return 'Zamanlayıcı sadece telefonda kurulabilir.';
          final sec = _int(a['seconds'], 60);
          await AndroidIntent(
            action: 'android.intent.action.SET_TIMER',
            arguments: <String, dynamic>{
              'android.intent.extra.alarm.LENGTH': sec,
              'android.intent.extra.alarm.MESSAGE': '${a['label'] ?? 'Jarvis'}',
              'android.intent.extra.alarm.SKIP_UI': true,
            },
          ).launch();
          return 'Zamanlayıcı kuruldu: $sec sn';
      }
    } catch (e) {
      return 'İşlem başarısız: $e';
    }
    return 'Bilinmeyen komut: $type';
  }
}
