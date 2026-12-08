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

/// Ayarlar. Eşitlemede en son değiştirilen (updatedAt) kazanır.
class Settings {
  final String provider; // gemini | openai | anthropic
  final String apiKey;
  final String model; // boşsa varsayılan model
  final String userName;
  final bool speak;
  final int updatedAt;

  const Settings({
    required this.provider,
    required this.apiKey,
    required this.model,
    required this.userName,
    required this.speak,
    required this.updatedAt,
  });

  static const empty = Settings(
    provider: 'gemini',
    apiKey: '',
    model: '',
    userName: '',
    speak: true,
    updatedAt: 0,
  );

  Settings copyWith({
    String? provider,
    String? apiKey,
    String? model,
    String? userName,
    bool? speak,
    int? updatedAt,
  }) =>
      Settings(
        provider: provider ?? this.provider,
        apiKey: apiKey ?? this.apiKey,
        model: model ?? this.model,
        userName: userName ?? this.userName,
        speak: speak ?? this.speak,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'provider': provider,
        'apiKey': apiKey,
        'model': model,
        'userName': userName,
        'speak': speak,
        'updatedAt': updatedAt,
      };

  factory Settings.fromJson(Map<String, dynamic> j) => Settings(
        provider: (j['provider'] as String?) ?? 'gemini',
        apiKey: (j['apiKey'] as String?) ?? '',
        model: (j['model'] as String?) ?? '',
        userName: (j['userName'] as String?) ?? '',
        speak: (j['speak'] as bool?) ?? true,
        updatedAt: ((j['updatedAt'] as num?) ?? 0).toInt(),
      );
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
