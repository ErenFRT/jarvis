import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

class CalEvent {
  final String title;
  final DateTime start;
  final bool allDay;
  CalEvent(this.title, this.start, this.allDay);
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Google / Outlook takviminin "gizli iCal adresi" üzerinden etkinlikleri okur.
class CalendarFeed {
  static Future<List<CalEvent>> fetch(String url) async {
    var u = url.trim();
    if (u.startsWith('webcal://')) u = 'https://${u.substring(9)}';
    final r = await http.get(Uri.parse(u)).timeout(const Duration(seconds: 20));
    if (r.statusCode >= 300) throw Exception('Takvim alınamadı (${r.statusCode})');
    return parse(utf8.decode(r.bodyBytes, allowMalformed: true));
  }

  static List<CalEvent> parse(String ics) {
    // Satır devamlarını birleştir (RFC 5545: boşlukla başlayan satır öncekinin devamı)
    final raw = ics.replaceAll('\r\n', '\n').split('\n');
    final lines = <String>[];
    for (final l in raw) {
      if ((l.startsWith(' ') || l.startsWith('\t')) && lines.isNotEmpty) {
        lines[lines.length - 1] += l.substring(1);
      } else {
        lines.add(l);
      }
    }
    final out = <CalEvent>[];
    String? title;
    DateTime? start;
    var allDay = false;
    var inEvent = false;
    for (final l in lines) {
      if (l == 'BEGIN:VEVENT') {
        inEvent = true;
        title = null;
        start = null;
        allDay = false;
      } else if (l == 'END:VEVENT') {
        if (inEvent && start != null) out.add(CalEvent(title ?? '(başlıksız)', start, allDay));
        inEvent = false;
      } else if (inEvent && l.startsWith('SUMMARY')) {
        title = _unescape(l.substring(l.indexOf(':') + 1));
      } else if (inEvent && l.startsWith('DTSTART')) {
        final head = l.substring(0, l.indexOf(':'));
        final v = l.substring(l.indexOf(':') + 1).trim();
        allDay = head.contains('VALUE=DATE') && !head.contains('DATE-TIME');
        start = _parseDate(v);
      }
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  static String _unescape(String s) =>
      s.replaceAll(r'\,', ',').replaceAll(r'\;', ';').replaceAll(r'\n', ' ').replaceAll(r'\\', r'\');

  static DateTime? _parseDate(String v) {
    try {
      final y = int.parse(v.substring(0, 4));
      final mo = int.parse(v.substring(4, 6));
      final d = int.parse(v.substring(6, 8));
      if (v.length < 15) return DateTime(y, mo, d);
      final h = int.parse(v.substring(9, 11));
      final mi = int.parse(v.substring(11, 13));
      final s = int.parse(v.substring(13, 15));
      if (v.endsWith('Z')) return DateTime.utc(y, mo, d, h, mi, s).toLocal();
      return DateTime(y, mo, d, h, mi, s); // TZID'li saatleri yerel saat kabul ediyoruz
    } catch (_) {
      return null;
    }
  }

  static String describe(CalEvent e) {
    final d = e.start;
    final date = '${_two(d.day)}.${_two(d.month)}';
    return e.allDay ? '$date (tüm gün) ${e.title}' : '$date ${_two(d.hour)}:${_two(d.minute)} ${e.title}';
  }

  /// Etkinliği takvim sitesinde hazır olarak açar; kullanıcı "Kaydet"e basar.
  static Future<String> addEvent(String provider, String title, DateTime start, int minutes) async {
    final end = start.add(Duration(minutes: minutes <= 0 ? 60 : minutes));
    String fmt(DateTime t) =>
        '${t.year}${_two(t.month)}${_two(t.day)}T${_two(t.hour)}${_two(t.minute)}00';
    String iso(DateTime t) =>
        '${t.year}-${_two(t.month)}-${_two(t.day)}T${_two(t.hour)}:${_two(t.minute)}:00';
    final Uri uri;
    if (provider == 'outlook') {
      uri = Uri.parse('https://outlook.live.com/calendar/0/deeplink/compose'
          '?subject=${Uri.encodeQueryComponent(title)}'
          '&startdt=${iso(start)}&enddt=${iso(end)}');
    } else {
      uri = Uri.parse('https://calendar.google.com/calendar/render?action=TEMPLATE'
          '&text=${Uri.encodeQueryComponent(title)}&dates=${fmt(start)}/${fmt(end)}');
    }
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    return ok
        ? 'Etkinlik takvimde hazırlandı, kaydetmek için "Kaydet"e bas.'
        : 'Takvim açılamadı.';
  }
}
