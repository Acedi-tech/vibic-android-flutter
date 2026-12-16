import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'demo_chats.dart';
import 'vibic_api.dart';

sealed class RealtimeNotice {
  const RealtimeNotice();
}

/// Complete, successful list refresh (both tabs and all pages).
class RefreshedChats extends RealtimeNotice {
  const RefreshedChats(this.chats);
  final List<PreviewChat> chats;
}

class RealtimeSync extends RealtimeNotice {
  const RealtimeSync({required this.refreshChats, this.disconnected = false});

  final bool disconnected;

  final bool refreshChats;
}

class RealtimeFrame extends RealtimeNotice {
  const RealtimeFrame(this.type, this.payload);

  final String type;
  final VibicJson payload;

  VibicJson? get message => switch (payload['message']) {
    final VibicJson message => message,
    _ => null,
  };

  String? get chatId {
    final parent = payload['chat_id'], nested = message?['chat_id'];
    if (parent != null && nested != null && parent != nested) return null;
    final id = nested ?? parent;
    return id is String && validResourceId(id) ? id : null;
  }
}

class ChatRealtime {
  ChatRealtime(this._api) : _session = _api.sessionGeneration;

  // Socket callbacks can outlive the account that obtained the ticket.
  final int _session;
  bool get _sameSession =>
      !_api.sessionExpired.value && _api.sessionGeneration == _session;

  final VibicApi _api;
  final _events = StreamController<RealtimeNotice>.broadcast();
  WebSocket? _socket;
  DateTime? _connectedAt;
  StreamSubscription<dynamic>? _subscription;
  Timer? _retryTimer;
  Timer? _syncTimer;
  final _typingCooldowns = <String, Timer>{};
  int _generation = 0;
  int _retrySeconds = 1;
  bool _running = false;

  Stream<RealtimeNotice> get events => _events.stream;

  void listRefreshed(List<PreviewChat> chats) {
    if (_sameSession && !_events.isClosed) _events.add(RefreshedChats(chats));
  }

  void refreshFromPush() {
    if (_running && !_events.isClosed && _sameSession) {
      _events.add(const RealtimeSync(refreshChats: true));
    }
  }

  void typing(String chatId) {
    final socket = _socket;
    if (!_running ||
        socket == null ||
        !_sameSession ||
        chatId.isEmpty ||
        _typingCooldowns.containsKey(chatId))
      return;
    try {
      socket.add(
        jsonEncode({
          'type': 'typing',
          'payload': {'chat_id': chatId},
        }),
      );
      _typingCooldowns[chatId] = Timer(
        const Duration(seconds: 3),
        () => _typingCooldowns.remove(chatId),
      );
    } on IOException {
      // Ephemeral signals are never queued for reconnect.
    } on StateError {
      // Socket closed between the user edit and this write.
    }
  }

  void start() {
    if (_running || _events.isClosed || !_sameSession) return;
    _running = true;
    _retrySeconds = 1;
    _syncTimer = Timer.periodic(const Duration(seconds: 20), (timer) {
      if (!_sameSession) return stop();
      // Reconcile missed chat previews even if the WebSocket stayed open.
      _events.add(
        RealtimeSync(refreshChats: _socket == null || timer.tick % 3 == 0),
      );
    });
    unawaited(_connect(++_generation));
  }

  void stop() {
    _running = false;
    _generation++;
    _retryTimer?.cancel();
    _syncTimer?.cancel();
    for (final timer in _typingCooldowns.values) {
      timer.cancel();
    }
    _typingCooldowns.clear();
    _dropSocket();
  }

  void dispose() {
    stop();
    unawaited(_events.close());
  }

  bool _isCurrent(int generation) {
    if (!_running || generation != _generation) return false;
    if (_sameSession) return true;
    stop();
    return false;
  }

  Future<void> _connect(int generation) async {
    if (!_isCurrent(generation)) return;
    try {
      final socket = await _api.openRealtime(
        connecting: () => _isCurrent(generation),
      );
      if (socket == null) return;
      if (!_isCurrent(generation)) {
        await socket.close();
        return;
      }
      _socket = socket;
      _connectedAt = DateTime.now();
      socket.pingInterval = const Duration(seconds: 25);
      _subscription = socket.listen(
        (frame) => _receive(generation, frame),
        onDone: () => _disconnected(generation, socket.closeCode),
        onError: (Object _) => _disconnected(generation, socket.closeCode),
        cancelOnError: true,
      );
      _events.add(const RealtimeSync(refreshChats: true));
    } on VibicProblem catch (error) {
      _disconnected(generation, null, retryAfter: error.retryAfter);
    } on IOException {
      _disconnected(generation, null);
    } on TimeoutException {
      _disconnected(generation, null);
    }
  }

  void _receive(int generation, Object? frame) {
    if (!_isCurrent(generation) || frame is! String) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(frame);
    } on FormatException {
      return;
    }
    if (decoded is! VibicJson || decoded['type'] is! String) return;
    final type = decoded['type'] as String;
    if (type == 'session.revoked') {
      unawaited(_revoke());
      return;
    }
    if (decoded['payload'] case final VibicJson payload) {
      _events.add(RealtimeFrame(type, payload));
    }
  }

  void _disconnected(int generation, int? closeCode, {int? retryAfter}) {
    if (!_isCurrent(generation)) return;
    if (closeCode == 4401) {
      unawaited(_revoke());
      return;
    }
    if (_connectedAt case final connected?
        when DateTime.now().difference(connected) >=
            const Duration(seconds: 30)) {
      _retrySeconds = 1;
    }
    _dropSocket();
    _events.add(const RealtimeSync(refreshChats: false, disconnected: true));
    final next = ++_generation;
    final delay = retryAfter ?? (closeCode == 1012 ? 2 : _retrySeconds);
    _retrySeconds = (_retrySeconds * 2).clamp(1, 30);
    _retryTimer = Timer(Duration(seconds: delay), () => _connect(next));
  }

  void _dropSocket() {
    final subscription = _subscription;
    final socket = _socket;
    _subscription = null;
    _socket = null;
    _connectedAt = null;
    unawaited(subscription?.cancel());
    if (socket != null)
      unawaited(socket.close().then<void>((_) {}, onError: (Object _) {}));
  }

  Future<void> _revoke() async {
    stop();
    try {
      await _api.revokeRealtimeSession();
    } on PlatformException {
      // The API still clears its in-memory session and notifies the app.
    }
  }
}
