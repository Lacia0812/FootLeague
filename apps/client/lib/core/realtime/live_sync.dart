import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as sio;
import '../config.dart';

/// Thin Socket.IO adapter shared by web and Android (no dart:io). Public data needs no token; a token adds the private notification room.
class LiveSync {
  LiveSync({String? Function()? token}) : _token = token;
  final String? Function()? _token;
  sio.Socket? _socket;
  final _events = StreamController<Map>.broadcast();
  final _notifications = StreamController<Map>.broadcast();
  final _connected = StreamController<bool>.broadcast();
  Stream<Map> get events => _events.stream;
  Stream<Map> get notifications => _notifications.stream;
  /// Emits true on every (re)connect so callers can resubscribe and fetch a fresh snapshot.
  Stream<bool> get connection => _connected.stream;
  bool get isConnected => _socket?.connected ?? false;

  static String origin() {
    final base = kIsWeb ? Uri.base : apiBaseUrl();
    return '${base.scheme}://${base.host}${base.hasPort ? ':${base.port}' : ''}';
  }

  void connect() {
    if (_socket != null) return;
    final token = _token?.call();
    final s = sio.io(origin(), sio.OptionBuilder().setTransports(['websocket']).setPath('/socket.io').setAuth({if (token != null) 'token': token}).enableReconnection().disableAutoConnect().build());
    s.onConnect((_) => _connected.add(true));
    s.onDisconnect((_) => _connected.add(false));
    s.on('match', (d) { if (d is Map) _events.add(d); });
    s.on('notification', (d) { if (d is Map) _notifications.add(d); });
    s.on('auth_error', (_) { /* token expired: the caller reconnects with a refreshed one */ });
    _socket = s; s.connect();
  }

  Future<Map> subscribe(String matchId) {
    final done = Completer<Map>();
    _socket?.emitWithAck('subscribe', {'matchId': matchId}, ack: (r) { if (!done.isCompleted) done.complete(r is Map ? r : {'ok': false}); });
    return done.future.timeout(const Duration(seconds: 8), onTimeout: () => {'ok': false, 'code': 'TIMEOUT'});
  }

  void unsubscribe(String matchId) => _socket?.emit('unsubscribe', {'matchId': matchId});

  void dispose() { _socket?.dispose(); _socket = null; _events.close(); _notifications.close(); _connected.close(); }
}
