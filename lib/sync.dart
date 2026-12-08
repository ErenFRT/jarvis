import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// Bilgisayarın yerel ağdaki IP adresleri (ev ağı adresleri önce).
Future<List<String>> lanAddresses() async {
  try {
    final ifs = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    final ips = <String>[];
    for (final i in ifs) {
      for (final a in i.addresses) {
        ips.add(a.address);
      }
    }
    int score(String ip) => ip.startsWith('192.168.')
        ? 0
        : ip.startsWith('10.')
            ? 1
            : ip.startsWith('172.')
                ? 2
                : 3;
    ips.sort((a, b) => score(a).compareTo(score(b)));
    return ips;
  } catch (_) {
    return <String>[];
  }
}

Map<String, dynamic>? _decode(dynamic data) {
  if (data is! String) return null;
  try {
    final m = jsonDecode(data);
    if (m is Map) return Map<String, dynamic>.from(m);
  } catch (_) {}
  return null;
}

/// Bilgisayar tarafı: yerel ağda WebSocket sunucusu açar, telefonlar bağlanır.
class SyncHost {
  final int port;
  final String token;
  final void Function(WebSocket ws) onConnect;
  final void Function() onDisconnect;
  final void Function(Map<String, dynamic> msg, WebSocket from) onMessage;

  HttpServer? _server;
  final List<WebSocket> _clients = [];

  SyncHost({
    required this.port,
    required this.token,
    required this.onConnect,
    required this.onDisconnect,
    required this.onMessage,
  });

  int get clientCount => _clients.length;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
    _server!.listen(_handle, onError: (_) {});
  }

  Future<void> _handle(HttpRequest req) async {
    if (req.uri.queryParameters['t'] != token || !WebSocketTransformer.isUpgradeRequest(req)) {
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
      return;
    }
    final ws = await WebSocketTransformer.upgrade(req);
    ws.pingInterval = const Duration(seconds: 15);
    _clients.add(ws);
    ws.listen(
      (data) {
        final m = _decode(data);
        if (m != null) onMessage(m, ws);
      },
      onDone: () {
        _clients.remove(ws);
        onDisconnect();
      },
      onError: (_) {},
      cancelOnError: false,
    );
    onConnect(ws);
  }

  void send(WebSocket ws, Map<String, dynamic> m) {
    try {
      ws.add(jsonEncode(m));
    } catch (_) {}
  }

  void broadcast(Map<String, dynamic> m, {WebSocket? except}) {
    final s = jsonEncode(m);
    for (final c in List.of(_clients)) {
      if (identical(c, except)) continue;
      try {
        c.add(s);
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    for (final c in List.of(_clients)) {
      try {
        await c.close();
      } catch (_) {}
    }
    _clients.clear();
    await _server?.close(force: true);
    _server = null;
  }
}

/// Telefon tarafı: QR'dan okunan bilgisayara bağlanır, koparsa tekrar dener.
class SyncClient {
  final Pairing pairing;
  final void Function() onConnect;
  final void Function() onDisconnect;
  final void Function(Map<String, dynamic> msg) onMessage;

  WebSocket? _ws;
  Timer? _retry;
  bool _disposed = false;
  bool _connecting = false;

  SyncClient({
    required this.pairing,
    required this.onConnect,
    required this.onDisconnect,
    required this.onMessage,
  });

  bool get connected => _ws != null;

  void start() {
    _tryConnect();
    _retry = Timer.periodic(const Duration(seconds: 8), (_) {
      if (_ws == null) _tryConnect();
    });
  }

  /// Uygulama öne geldiğinde hemen tekrar dene.
  void poke() {
    if (_ws == null) _tryConnect();
  }

  Future<void> _tryConnect() async {
    if (_connecting || _disposed) return;
    _connecting = true;
    for (final h in pairing.hosts) {
      try {
        final url = 'ws://$h:${pairing.port}/?t=${Uri.encodeQueryComponent(pairing.token)}';
        final ws = await WebSocket.connect(url).timeout(const Duration(seconds: 3));
        if (_disposed) {
          await ws.close();
          break;
        }
        ws.pingInterval = const Duration(seconds: 15);
        _ws = ws;
        ws.listen(
          (data) {
            final m = _decode(data);
            if (m != null) onMessage(m);
          },
          onDone: () {
            if (identical(_ws, ws)) {
              _ws = null;
              if (!_disposed) onDisconnect();
            }
          },
          onError: (_) {},
          cancelOnError: false,
        );
        onConnect();
        break;
      } catch (_) {
        // sıradaki adresi dene
      }
    }
    _connecting = false;
  }

  void send(Map<String, dynamic> m) {
    try {
      _ws?.add(jsonEncode(m));
    } catch (_) {}
  }

  void dispose() {
    _disposed = true;
    _retry?.cancel();
    try {
      _ws?.close();
    } catch (_) {}
    _ws = null;
  }
}
