import 'dart:math';

String newId() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
}

/// Sohbetteki tek bir mesaj. Cihazlar arasında `id` ile eşitlenir.
class ChatMessage {
  final String id;
  final String role; // 'user' | 'assistant'
  final String text;
  final int time;
  final String device; // 'phone' | 'pc'

  const ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.time,
    required this.device,
  });

  factory ChatMessage.create(String role, String text, String device) => ChatMessage(
        id: newId(),
        role: role,
        text: text,
        time: DateTime.now().millisecondsSinceEpoch,
        device: device,
      );

  bool get isUser => role == 'user';

  Map<String, dynamic> toJson() =>
      {'id': id, 'role': role, 'text': text, 'time': time, 'device': device};

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        id: j['id'] as String,
        role: j['role'] as String,
        text: j['text'] as String,
        time: (j['time'] as num).toInt(),
        device: (j['device'] as String?) ?? 'phone',
      );
}

/// Jarvis'in kullanıcı hakkında hatırladığı tek bir bilgi.
class MemoryItem {
  final String id;
  final String text;
  final int time;
  final bool deleted;

  const MemoryItem({
    required this.id,
    required this.text,
    required this.time,
    this.deleted = false,
  });

  factory MemoryItem.create(String text) =>
      MemoryItem(id: newId(), text: text, time: DateTime.now().millisecondsSinceEpoch);

  MemoryItem markDeleted() => MemoryItem(id: id, text: text, time: time, deleted: true);

  Map<String, dynamic> toJson() => {'id': id, 'text': text, 'time': time, 'deleted': deleted};

  factory MemoryItem.fromJson(Map<String, dynamic> j) => MemoryItem(
        id: j['id'] as String,
        text: j['text'] as String,
        time: (j['time'] as num).toInt(),
        deleted: (j['deleted'] as bool?) ?? false,
      );
}

/// Hatırlatıcı. Cihazlar arasında eşitlenir; aynı id'de en son güncellenen kazanır.
class Reminder {
  final String id;
  final String text;
  final int due; // ms; 0 = zamansız
  final bool done;
  final bool deleted;
  final int updatedAt;

  const Reminder({
    required this.id,
    required this.text,
    required this.due,
    this.done = false,
    this.deleted = false,
    required this.updatedAt,
  });

  factory Reminder.create(String text, int due) => Reminder(
      id: newId(), text: text, due: due, updatedAt: DateTime.now().millisecondsSinceEpoch);

  Reminder copyWith({bool? done, bool? deleted}) => Reminder(
        id: id,
        text: text,
        due: due,
        done: done ?? this.done,
        deleted: deleted ?? this.deleted,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'due': due,
        'done': done,
        'deleted': deleted,
        'updatedAt': updatedAt,
      };

  factory Reminder.fromJson(Map<String, dynamic> j) => Reminder(
        id: j['id'] as String,
        text: j['text'] as String,
        due: ((j['due'] as num?) ?? 0).toInt(),
        done: (j['done'] as bool?) ?? false,
        deleted: (j['deleted'] as bool?) ?? false,
        updatedAt: ((j['updatedAt'] as num?) ?? 0).toInt(),
      );
}

/// Ayarlar. Eşitlemede en son değiştirilen (updatedAt) kazanır.
class Settings {
  final String provider; // gemini | openai | anthropic
  final String apiKey;
  final String model; // boşsa varsayılan model
  final String userName;
  final bool speak;
  // Canlı (gerçek zamanlı) sesli sohbet — Gemini Live
  final String liveKey; // sağlayıcı Gemini değilse canlı sohbet için ayrı Gemini anahtarı
  final String liveModel;
  final String voice;
  final String city; // hava durumu için
  final Map<String, String> contacts; // rehber: ad -> telefon
  final String icsUrl; // takvimin gizli iCal adresi
  final String calendarProvider; // google | outlook
  final int updatedAt;

  const Settings({
    required this.provider,
    required this.apiKey,
    required this.model,
    required this.userName,
    required this.speak,
    required this.liveKey,
    required this.liveModel,
    required this.voice,
    required this.city,
    this.contacts = const {},
    this.icsUrl = '',
    this.calendarProvider = 'google',
    required this.updatedAt,
  });

  static const defaultLiveModel = 'gemini-3.8-live';
  static const defaultVoice = 'Charon';
  static const defaultCity = 'İstanbul';

  static const empty = Settings(
    provider: 'gemini',
    apiKey: '',
    model: '',
    userName: '',
    speak: true,
    liveKey: '',
    liveModel: defaultLiveModel,
    voice: defaultVoice,
    city: defaultCity,
    updatedAt: 0,
  );

  /// Canlı sohbette kullanılacak Gemini anahtarı.
  String get liveApiKey => (provider == 'gemini' ? apiKey : liveKey).trim();

  Settings copyWith({
    String? provider,
    String? apiKey,
    String? model,
    String? userName,
    bool? speak,
    String? liveKey,
    String? liveModel,
    String? voice,
    String? city,
    Map<String, String>? contacts,
    String? icsUrl,
    String? calendarProvider,
    int? updatedAt,
  }) =>
      Settings(
        provider: provider ?? this.provider,
        apiKey: apiKey ?? this.apiKey,
        model: model ?? this.model,
        userName: userName ?? this.userName,
        speak: speak ?? this.speak,
        liveKey: liveKey ?? this.liveKey,
        liveModel: liveModel ?? this.liveModel,
        voice: voice ?? this.voice,
        city: city ?? this.city,
        contacts: contacts ?? this.contacts,
        icsUrl: icsUrl ?? this.icsUrl,
        calendarProvider: calendarProvider ?? this.calendarProvider,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'provider': provider,
        'apiKey': apiKey,
        'model': model,
        'userName': userName,
        'speak': speak,
        'liveKey': liveKey,
        'liveModel': liveModel,
        'voice': voice,
        'city': city,
        'contacts': contacts,
        'icsUrl': icsUrl,
        'calendarProvider': calendarProvider,
        'updatedAt': updatedAt,
      };

  factory Settings.fromJson(Map<String, dynamic> j) {
    final lm = (j['liveModel'] as String?) ?? '';
    final v = (j['voice'] as String?) ?? '';
    final city = (j['city'] as String?) ?? '';
    return Settings(
      provider: (j['provider'] as String?) ?? 'gemini',
      apiKey: (j['apiKey'] as String?) ?? '',
      model: (j['model'] as String?) ?? '',
      userName: (j['userName'] as String?) ?? '',
      speak: (j['speak'] as bool?) ?? true,
      liveKey: (j['liveKey'] as String?) ?? '',
      liveModel: lm.trim().isEmpty ? defaultLiveModel : lm,
      voice: v.trim().isEmpty ? defaultVoice : v,
      city: city.trim().isEmpty ? defaultCity : city,
      contacts: j['contacts'] is Map
          ? (j['contacts'] as Map).map((k, v) => MapEntry('$k', '$v'))
          : const {},
      icsUrl: (j['icsUrl'] as String?) ?? '',
      calendarProvider: (j['calendarProvider'] as String?) ?? 'google',
      updatedAt: ((j['updatedAt'] as num?) ?? 0).toInt(),
    );
  }
}

/// Telefonun bağlandığı bilgisayarın adresi (QR'dan okunur).
class Pairing {
  final List<String> hosts;
  final int port;
  final String token;

  const Pairing({required this.hosts, required this.port, required this.token});

  Map<String, dynamic> toJson() => {'hosts': hosts, 'port': port, 'token': token};

  factory Pairing.fromJson(Map<String, dynamic> j) => Pairing(
        hosts: List<String>.from(j['hosts'] as List),
        port: (j['port'] as num).toInt(),
        token: j['token'] as String,
      );
}
