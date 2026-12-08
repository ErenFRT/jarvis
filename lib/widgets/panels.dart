import 'dart:async';

import 'package:flutter/material.dart';

import '../calendar.dart';
import '../controller.dart';
import '../weather.dart';
import 'orb.dart';

const _trDays = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];
const _trDaysShort = ['Pt', 'Sa', 'Ça', 'Pe', 'Cu', 'Ct', 'Pz'];
const _trMonths = [
  'Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran',
  'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'
];

String _two(int n) => n.toString().padLeft(2, '0');

/// Cam görünümlü pano kartı.
class HudCard extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? trailing;
  const HudCard({super.key, required this.title, required this.child, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: const Color(0xCC041414),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x3300D4C0)),
        boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 16)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(width: 3, height: 12, color: jarvisOrange),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 11,
                    letterSpacing: 2.2,
                    color: jarvisCyanColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

// ---------------- Saat ----------------

class ClockCard extends StatefulWidget {
  const ClockCard({super.key});

  @override
  State<ClockCard> createState() => _ClockCardState();
}

class _ClockCardState extends State<ClockCard> {
  late Timer _t;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _now = DateTime.now()));
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = _now;
    return HudCard(
      title: 'Saat',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('${_two(d.hour)}:${_two(d.minute)}',
                  style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w200, height: 1)),
              const SizedBox(width: 6),
              Text(_two(d.second), style: const TextStyle(fontSize: 18, color: Colors.white38)),
            ],
          ),
          const SizedBox(height: 6),
          Text('${_trDays[d.weekday - 1]}, ${d.day} ${_trMonths[d.month - 1]} ${d.year}',
              style: const TextStyle(color: Colors.white70)),
        ],
      ),
    );
  }
}

// ---------------- Zamanlayıcı ----------------

class TimerCard extends StatelessWidget {
  final JarvisController c;
  const TimerCard({super.key, required this.c});

  @override
  Widget build(BuildContext context) {
    final left = c.timerEnd - DateTime.now().millisecondsSinceEpoch;
    final running = c.timerEnd > 0 && left > 0;
    return HudCard(
      title: 'Zamanlayıcı',
      trailing: running
          ? InkWell(
              onTap: c.cancelTimer,
              child: const Icon(Icons.close, size: 18, color: Colors.white54),
            )
          : null,
      child: running
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_two(left ~/ 60000)}:${_two((left ~/ 1000) % 60)}',
                  style: const TextStyle(
                      fontSize: 40, fontWeight: FontWeight.w300, color: jarvisOrange),
                ),
                if (c.timerLabel.isNotEmpty)
                  Text(c.timerLabel, style: const TextStyle(color: Colors.white60)),
              ],
            )
          : Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [1, 5, 10, 25]
                  .map((m) => ActionChip(
                        label: Text('$m dk'),
                        onPressed: () => c.startTimer(m * 60),
                      ))
                  .toList(),
            ),
    );
  }
}

// ---------------- Hatırlatıcılar ----------------

class RemindersCard extends StatefulWidget {
  final JarvisController c;
  const RemindersCard({super.key, required this.c});

  @override
  State<RemindersCard> createState() => _RemindersCardState();
}

class _RemindersCardState extends State<RemindersCard> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _add() {
    final t = _input.text.trim();
    if (t.isEmpty) return;
    widget.c.addReminder(t, 0);
    _input.clear();
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.c.activeReminders;
    return HudCard(
      title: 'Hatırlatıcılar',
      child: Column(
        children: [
          if (list.isEmpty)
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('"Yarın 9\'da toplantıyı hatırlat" diyebilirsin.',
                  style: TextStyle(color: Colors.white38, fontSize: 13)),
            ),
          for (final r in list)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  InkWell(
                    onTap: () => widget.c.completeReminder(r.id),
                    child: const Icon(Icons.radio_button_unchecked,
                        size: 18, color: jarvisCyanColor),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(r.text)),
                  if (r.due > 0)
                    Text(_dueLabel(r.due),
                        style: const TextStyle(color: Colors.white54, fontSize: 12)),
                  InkWell(
                    onTap: () => widget.c.deleteReminder(r.id),
                    child: const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Icon(Icons.close, size: 15, color: Colors.white30),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 6),
          TextField(
            controller: _input,
            onSubmitted: (_) => _add(),
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Not ekle…',
              border: InputBorder.none,
              suffixIcon: IconButton(
                icon: const Icon(Icons.add, size: 18),
                onPressed: _add,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _dueLabel(int due) {
    final d = DateTime.fromMillisecondsSinceEpoch(due);
    final n = DateTime.now();
    final sameDay = d.year == n.year && d.month == n.month && d.day == n.day;
    final time = '${_two(d.hour)}:${_two(d.minute)}';
    return sameDay ? time : '${d.day} ${_trMonths[d.month - 1].substring(0, 3)} $time';
  }
}

// ---------------- Hava durumu ----------------

class WeatherCard extends StatelessWidget {
  final JarvisController c;
  const WeatherCard({super.key, required this.c});

  @override
  Widget build(BuildContext context) {
    final w = c.weather;
    return HudCard(
      title: 'Hava durumu',
      trailing: InkWell(
        onTap: c.refreshWeather,
        child: const Icon(Icons.refresh, size: 16, color: Colors.white38),
      ),
      child: w == null
          ? Text(c.weatherError.isEmpty ? 'Yükleniyor…' : c.weatherError,
              style: const TextStyle(color: Colors.white54))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Weather.icon(w.code), size: 44, color: jarvisCyanColor),
                    const SizedBox(width: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${w.temp.round()}°',
                            style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w300)),
                        Text('${w.city} · ${Weather.describe(w.code)}',
                            style: const TextStyle(color: Colors.white70)),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: w.days.take(5).map((d) {
                    return Column(
                      children: [
                        Text(_trDaysShort[d.date.weekday - 1],
                            style: const TextStyle(fontSize: 11, color: Colors.white54)),
                        const SizedBox(height: 4),
                        Icon(Weather.icon(d.code), size: 18, color: Colors.white70),
                        const SizedBox(height: 4),
                        Text('${d.max.round()}°', style: const TextStyle(fontSize: 12)),
                        Text('${d.min.round()}°',
                            style: const TextStyle(fontSize: 11, color: Colors.white38)),
                      ],
                    );
                  }).toList(),
                ),
              ],
            ),
    );
  }
}

// ---------------- Takvim ----------------

class CalendarCard extends StatelessWidget {
  final JarvisController c;
  const CalendarCard({super.key, required this.c});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final first = DateTime(now.year, now.month, 1);
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final offset = first.weekday - 1; // Pazartesi başlangıç
    final marked = <int>{};
    for (final r in c.activeReminders) {
      if (r.due == 0) continue;
      final d = DateTime.fromMillisecondsSinceEpoch(r.due);
      if (d.year == now.year && d.month == now.month) marked.add(d.day);
    }
    for (final e in c.events) {
      if (e.start.year == now.year && e.start.month == now.month) marked.add(e.start.day);
    }
    final cells = <Widget>[
      for (final d in _trDaysShort)
        Center(
            child: Text(d, style: const TextStyle(fontSize: 11, color: Colors.white38))),
      for (var i = 0; i < offset; i++) const SizedBox(),
      for (var day = 1; day <= daysInMonth; day++)
        Center(
          child: Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: day == now.day
                ? const BoxDecoration(color: jarvisCyanColor, shape: BoxShape.circle)
                : null,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('$day',
                    style: TextStyle(
                      fontSize: 12,
                      color: day == now.day ? Colors.black : Colors.white70,
                      fontWeight: day == now.day ? FontWeight.w700 : FontWeight.w400,
                    )),
                if (marked.contains(day) && day != now.day)
                  Container(
                    width: 4,
                    height: 4,
                    decoration:
                        const BoxDecoration(color: jarvisCyanColor, shape: BoxShape.circle),
                  ),
              ],
            ),
          ),
        ),
    ];
    return HudCard(
      title: '${_trMonths[now.month - 1]} ${now.year}',
      child: GridView.count(
        crossAxisCount: 7,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        childAspectRatio: 1.15,
        children: cells,
      ),
    );
  }
}

// ---------------- Cihaz bağlantısı ----------------

class LinkCard extends StatelessWidget {
  final JarvisController c;
  final VoidCallback onPair;
  const LinkCard({super.key, required this.c, required this.onPair});

  @override
  Widget build(BuildContext context) {
    final String text;
    if (c.linked) {
      text = c.isDesktop
          ? 'Telefon bağlı (${c.host?.clientCount ?? 0})'
          : 'Bilgisayara bağlı';
    } else if (c.isDesktop) {
      text = 'Telefon bağlı değil';
    } else {
      text = c.pairing == null ? 'Bilgisayarla eşleşmedi' : 'Bilgisayar şu an ulaşılamıyor';
    }
    return HudCard(
      title: c.isDesktop ? 'Telefon' : 'Bilgisayar',
      child: Row(
        children: [
          Icon(c.isDesktop ? Icons.smartphone : Icons.computer,
              color: c.linked ? const Color(0xFF00FF88) : Colors.white38),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
          TextButton(
            onPressed: onPair,
            child: Text(c.isDesktop ? 'QR göster' : 'QR okut'),
          ),
        ],
      ),
    );
  }
}


// ---------------- Sistem ----------------

class SystemCard extends StatelessWidget {
  final JarvisController c;
  const SystemCard({super.key, required this.c});

  Widget _bar(String label, double? pct, String extra) {
    final v = ((pct ?? 0) / 100).clamp(0.0, 1.0);
    final hot = (pct ?? 0) > 85;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70))),
              Text(pct == null ? '—' : '%${pct.round()}$extra',
                  style: TextStyle(fontSize: 12, color: hot ? jarvisOrange : Colors.white)),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: v,
              minHeight: 5,
              backgroundColor: const Color(0x2200D4C0),
              color: hot ? jarvisOrange : jarvisCyanColor,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = c.sys;
    return HudCard(
      title: 'Sistem',
      child: s == null
          ? const Text('Okunuyor…', style: TextStyle(color: Colors.white54))
          : Column(
              children: [
                _bar('İşlemci', s.cpu, ''),
                _bar('Bellek', s.ramUsed, ' · ${s.ramTotalGb.toStringAsFixed(0)} GB'),
                _bar('Disk (C:)', s.diskUsed, ' · ${s.diskFreeGb.toStringAsFixed(0)} GB boş'),
                if (s.battery != null)
                  _bar(s.charging ? 'Pil (şarj oluyor)' : 'Pil', s.battery!.toDouble(), ''),
              ],
            ),
    );
  }
}

// ---------------- Yaklaşan etkinlikler ----------------

class EventsCard extends StatelessWidget {
  final JarvisController c;
  const EventsCard({super.key, required this.c});

  @override
  Widget build(BuildContext context) {
    final up = c.upcomingEvents(14).take(6).toList();
    return HudCard(
      title: 'Ajanda',
      child: c.settings.icsUrl.isEmpty
          ? const Text("Takvimini bağlamak için Ayarlar'a iCal adresini ekle.",
              style: TextStyle(color: Colors.white38, fontSize: 13))
          : up.isEmpty
              ? Text(c.calendarError.isNotEmpty ? c.calendarError : 'Yaklaşan etkinlik yok.',
                  style: const TextStyle(color: Colors.white38, fontSize: 13))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: up
                      .map((e) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  margin: const EdgeInsets.only(top: 5, right: 8),
                                  width: 6,
                                  height: 6,
                                  decoration: const BoxDecoration(
                                      color: jarvisOrange, shape: BoxShape.circle),
                                ),
                                Expanded(
                                  child: Text(CalendarFeed.describe(e),
                                      style: const TextStyle(fontSize: 13)),
                                ),
                              ],
                            ),
                          ))
                      .toList(),
                ),
    );
  }
}
