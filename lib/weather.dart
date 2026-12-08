import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class DayForecast {
  final DateTime date;
  final double max;
  final double min;
  final int code;
  DayForecast(this.date, this.max, this.min, this.code);
}

class WeatherNow {
  final String city;
  final double temp;
  final int code;
  final double wind;
  final List<DayForecast> days;
  final DateTime fetchedAt;
  WeatherNow(this.city, this.temp, this.code, this.wind, this.days, this.fetchedAt);

  String get summary =>
      '$city: ${temp.round()}°C, ${Weather.describe(code)}, rüzgâr ${wind.round()} km/s. '
      '${days.isNotEmpty ? 'Bugün en yüksek ${days.first.max.round()}°, en düşük ${days.first.min.round()}°.' : ''}';
}

/// Open-Meteo: ücretsiz, anahtar gerektirmez.
class Weather {
  static Future<WeatherNow> fetch(String city) async {
    final geo = await http
        .get(Uri.parse('https://geocoding-api.open-meteo.com/v1/search'
            '?name=${Uri.encodeQueryComponent(city)}&count=1&language=tr&format=json'))
        .timeout(const Duration(seconds: 15));
    final g = jsonDecode(utf8.decode(geo.bodyBytes));
    final results = g['results'];
    if (results is! List || results.isEmpty) {
      throw Exception('Şehir bulunamadı: $city');
    }
    final r = results.first;
    final lat = r['latitude'];
    final lon = r['longitude'];
    final name = '${r['name'] ?? city}';

    final f = await http
        .get(Uri.parse('https://api.open-meteo.com/v1/forecast'
            '?latitude=$lat&longitude=$lon'
            '&current=temperature_2m,weather_code,wind_speed_10m'
            '&daily=weather_code,temperature_2m_max,temperature_2m_min'
            '&timezone=auto&forecast_days=5'))
        .timeout(const Duration(seconds: 15));
    final j = jsonDecode(utf8.decode(f.bodyBytes));
    final cur = j['current'];
    final daily = j['daily'];
    final days = <DayForecast>[];
    final times = daily['time'] as List;
    for (var i = 0; i < times.length; i++) {
      days.add(DayForecast(
        DateTime.parse(times[i] as String),
        (daily['temperature_2m_max'][i] as num).toDouble(),
        (daily['temperature_2m_min'][i] as num).toDouble(),
        (daily['weather_code'][i] as num).toInt(),
      ));
    }
    return WeatherNow(
      name,
      (cur['temperature_2m'] as num).toDouble(),
      (cur['weather_code'] as num).toInt(),
      (cur['wind_speed_10m'] as num).toDouble(),
      days,
      DateTime.now(),
    );
  }

  static String describe(int c) {
    if (c == 0) return 'açık';
    if (c <= 2) return 'parçalı bulutlu';
    if (c == 3) return 'kapalı';
    if (c == 45 || c == 48) return 'sisli';
    if (c >= 51 && c <= 57) return 'çiseleyen yağmur';
    if (c >= 61 && c <= 67) return 'yağmurlu';
    if (c >= 71 && c <= 77) return 'karlı';
    if (c >= 80 && c <= 82) return 'sağanak yağışlı';
    if (c == 85 || c == 86) return 'kar sağanaklı';
    if (c >= 95) return 'gök gürültülü fırtına';
    return 'değişken';
  }

  static IconData icon(int c) {
    if (c == 0) return Icons.wb_sunny_outlined;
    if (c <= 2) return Icons.wb_cloudy_outlined;
    if (c == 3) return Icons.cloud_outlined;
    if (c == 45 || c == 48) return Icons.foggy;
    if ((c >= 71 && c <= 77) || c == 85 || c == 86) return Icons.ac_unit;
    if (c >= 95) return Icons.thunderstorm;
    if (c >= 51) return Icons.water_drop_outlined;
    return Icons.wb_cloudy_outlined;
  }
}
