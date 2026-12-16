import 'dart:async';

import 'vibic_api.dart';

abstract interface class PushDevice {
  Future<bool> initialize();
  Future<bool> hasPermission({required bool prompt});
  Future<String?> token();
  Stream<String> get rotations;
  Stream<VibicJson> get foreground;
  Stream<VibicJson> get opened;
  Future<VibicJson?> initialMessage();
}

/// One instance per authenticated account. Never persist device tokens in app
/// preferences or include notification content in diagnostic messages.
class PushSession {
  PushSession(
    this.api,
    this.device, {
    required this.onOpen,
    required this.onSync,
  }) : _generation = api.sessionGeneration;

  final int _generation;
  final VibicApi api;
  final PushDevice device;
  final void Function(String chatId) onOpen;
  final void Function() onSync;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  bool _closed = false;
  bool _ready = false;
  bool _started = false;
  bool _allowed = false;
  Timer? _tokenRetry;
  static const _retrySeconds = [1, 2, 4, 8];
  int _tokenVersion = 0;
  int _revision = 0;
  String? _lastOpened;
  String? _registered;
  bool _synced = false;
  Future<void> _pending = Future.value();

  bool get _active =>
      !_closed &&
      !api.sessionExpired.value &&
      api.sessionGeneration == _generation;

  Future<void> start() async {
    if (_started || !_active) return;
    _started = true;
    api.sessionExpired.addListener(_onSessionChange);
    try {
      if (!await device.initialize() || !_active) return;
      _ready = true;
      _subscriptions.addAll([
        device.rotations.listen((token) {
          if (_active && _allowed) {
            _tokenRetry?.cancel();
            _tokenVersion++;
            unawaited(_enqueue(token, _revision));
          }
        }, onError: _ignore),
        device.foreground.listen((data) {
          if (_active && _allowed && _destination(data) != null) onSync();
        }, onError: _ignore),
        device.opened.listen(_open, onError: _ignore),
      ]);
      unawaited(_initial());
      await refresh(prompt: true);
    } on Exception {
      // GMS or a local Firebase configuration may be missing.
    }
  }

  static void _ignore(Object _) {}

  Future<void> _initial() async {
    try {
      final initial = await device.initialMessage();
      if (initial != null && _lastOpened == null) _open(initial);
    } on Exception {
      // A missing launch intent does not prevent login.
    }
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  String? _destination(VibicJson data) {
    final chat = data['chat_id'];
    final message = data['message_id'];
    if (data['type'] != 'message' ||
        chat is! String ||
        message is! String ||
        !_uuid.hasMatch(chat) ||
        !_uuid.hasMatch(message))
      return null;
    return chat;
  }

  void _open(VibicJson data) {
    final chat = _destination(data);
    if (!_active || chat == null || data['message_id'] == _lastOpened) return;
    _lastOpened = data['message_id'] as String;
    onOpen(chat);
  }

  Future<void> refresh({bool? enabled, bool prompt = false}) async {
    if (!_active || !_ready || !api.secureTransport) return;
    _tokenRetry?.cancel();
    final revision = ++_revision;
    if (enabled == false) _allowed = false;
    try {
      final setting =
          enabled ??
          (await api.authorized('GET', '/me/settings'))['push_enabled'];
      if (!_active || revision != _revision || setting is! bool) return;
      final permitted = setting && await device.hasPermission(prompt: prompt);
      if (!_active || revision != _revision) return;
      _allowed = permitted;
      if (!permitted) {
        await _enqueue(null, revision);
        return;
      }
      await _readToken(revision, _tokenVersion, 0);
    } on Exception {
      // Reconcile again on resume. A failed provider must not block chat.
    }
  }

  // APNs registration can finish after iOS grants notification permission.
  // A missing token is not a request to unregister the current device.
  Future<void> _readToken(int revision, int version, int attempt) async {
    bool current() =>
        _active &&
        _allowed &&
        revision == _revision &&
        version == _tokenVersion;
    if (!current()) return;
    try {
      final token = await device.token();
      if (!current()) return;
      if (token != null) {
        await _enqueue(token, revision);
      } else if (attempt < _retrySeconds.length) {
        _tokenRetry = Timer(Duration(seconds: _retrySeconds[attempt]), () {
          unawaited(_readToken(revision, version, attempt + 1));
        });
      }
    } on Exception {
      // Provider errors can be reconciled on the next foreground refresh.
    }
  }

  // Serialize token replacement and removal, so an in-flight PUT cannot
  // complete after a later DELETE for the same session.
  Future<void> _enqueue(String? token, int revision) {
    if (token != null && (token.trim().isEmpty || token.length > 4096)) {
      return Future.value();
    }
    return _pending = _pending.then((_) async {
      if (!_active ||
          revision != _revision ||
          !api.secureTransport ||
          (_synced && token == _registered))
        return;
      try {
        if (token == null) {
          await api.authorized('DELETE', '/me/push-token');
        } else {
          await api.authorized(
            'PUT',
            '/me/push-token',
            body: {'provider': 'fcm', 'token': token},
          );
        }
        if (!_active) return;
        _registered = token;
        _synced = true;
      } on VibicProblem {
        _synced = false;
      }
    });
  }

  void _onSessionChange() {
    if (api.sessionExpired.value) dispose();
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _tokenRetry?.cancel();
    api.sessionExpired.removeListener(_onSessionChange);
    _registered = null;
    _lastOpened = null;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
  }
}
