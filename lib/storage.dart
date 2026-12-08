import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// Cihazdaki kalıcı kayıt (ayarlar, sohbet, hafıza, eşleşme).
class Store {
  late SharedPreferences _p;

  Future<void> init() async {
    _p = await SharedPreferences.getInstance();
  }

  T? _read<T>(String key, T Function(dynamic json) parse) {
    final s = _p.getString(key);
    if (s == null) return null;
    try {
      return parse(jsonDecode(s));
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(String key, Object value) => _p.setString(key, jsonEncode(value));

  Settings loadSettings() =>
      _read('settings', (j) => Settings.fromJson(Map<String, dynamic>.from(j as Map))) ??
      Settings.empty;

  Future<void> saveSettings(Settings s) => _write('settings', s.toJson());

  List<ChatMessage> loadMessages() =>
      _read(
        'messages',
        (j) => (j as List)
            .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      ) ??
      <ChatMessage>[];

  Future<void> saveMessages(List<ChatMessage> list) =>
      _write('messages', list.map((m) => m.toJson()).toList());

  List<MemoryItem> loadMemory() =>
      _read(
        'memory',
        (j) => (j as List)
            .map((e) => MemoryItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      ) ??
      <MemoryItem>[];

  Future<void> saveMemory(List<MemoryItem> list) =>
      _write('memory', list.map((m) => m.toJson()).toList());

  List<Reminder> loadReminders() =>
      _read(
        'reminders',
        (j) => (j as List)
            .map((e) => Reminder.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      ) ??
      <Reminder>[];

  Future<void> saveReminders(List<Reminder> list) =>
      _write('reminders', list.map((m) => m.toJson()).toList());

  Pairing? loadPairing() =>
      _read('pairing', (j) => Pairing.fromJson(Map<String, dynamic>.from(j as Map)));

  Future<void> savePairing(Pairing p) => _write('pairing', p.toJson());

  Future<void> clearPairing() => _p.remove('pairing');

  int getInt(String key) => _p.getInt(key) ?? 0;

  Future<void> setInt(String key, int value) => _p.setInt(key, value);

  String? getString(String key) => _p.getString(key);

  Future<void> setString(String key, String value) => _p.setString(key, value);
}
