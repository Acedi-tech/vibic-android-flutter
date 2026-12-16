import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'history_cache.dart';
import 'photo_cache.dart';
import 'sanction.dart';

part 'media_upload.dart';

typedef VibicJson = Map<String, dynamic>;
typedef VibicSocketConnector = Future<WebSocket> Function(Uri url);

Future<WebSocket> _connectVibicSocket(Uri url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    return await WebSocket.connect(
      url.toString(),
      customClient: client,
    ).timeout(const Duration(seconds: 10));
  } finally {
    client.close(force: true);
  }
}

/// Only the explicit internal build can select the fixed HTTP test origin.
const internalV2Url = 'http://176.123.162.135:8080/v2';

Uri? _buildEndpoint() => configuredApiEndpoint(
  android: Platform.isAndroid,
  iosDebug: Platform.isIOS && kDebugMode,
  iosInternalTestFlight:
      Platform.isIOS &&
      kReleaseMode &&
      const bool.fromEnvironment('VIBIC_TESTFLIGHT_STAND'),
  internalHttp: const bool.fromEnvironment('VIBIC_INTERNAL_HTTP'),
  hasDemoFlag: const bool.hasEnvironment('VIBIC_INTERNAL_DEMO'),
  apiUrl: const bool.hasEnvironment('VIBIC_API_URL')
      ? const String.fromEnvironment('VIBIC_API_URL')
      : null,
);

@visibleForTesting
Uri? configuredApiEndpoint({
  required bool android,
  required bool iosDebug,
  bool iosInternalTestFlight = false,
  required bool internalHttp,
  required bool hasDemoFlag,
  required String? apiUrl,
}) {
  if (hasDemoFlag || (iosInternalTestFlight && !internalHttp)) return null;
  if (internalHttp) {
    if ((!android && !iosDebug && !iosInternalTestFlight) || apiUrl != null)
      return null;
    return Uri.parse(internalV2Url);
  }
  return secureApiEndpoint(apiUrl ?? '');
}

Uri? secureApiEndpoint(String value) {
  // Reject credentials, path traversal, query strings and fragments before
  // parsing. Uri.parse would otherwise normalize some of these away.
  if (!RegExp(r'^https://[a-zA-Z0-9.-]+(:[0-9]{1,5})?/v2/?$').hasMatch(value))
    return null;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.host
          .split('.')
          .any(
            (label) =>
                label.isEmpty ||
                label.startsWith('-') ||
                label.endsWith('-') ||
                label.length > 63,
          )) {
    return null;
  }
  return uri.replace(path: '/v2');
}

class VibicProblem implements Exception {
  const VibicProblem(
    this.message, {
    this.status,
    this.code,
    this.retryAfter,
    this.connectionFailed = false,
  });

  final String message;
  final int? status;
  final String? code;
  final int? retryAfter;
  final bool connectionFailed;
}

class SmsChallenge {
  const SmsChallenge({required this.retryAfter, required this.codeLength});

  factory SmsChallenge.fromJson(VibicJson json) {
    final retry = json['retry_after'];
    final length = json['code_length'];
    if (retry is! int || retry < 0 || length != 6 || length is! int) {
      throw const VibicProblem('Сервер вернул неверные параметры кода.');
    }
    return SmsChallenge(retryAfter: retry, codeLength: length);
  }

  final int retryAfter;
  final int codeLength;
}

class _Tokens {
  _Tokens(this.access, this.refresh, this.expiresAt);

  factory _Tokens.fromJson(VibicJson json) {
    final access = json['access_token'];
    final refresh = json['refresh_token'];
    final expires = json['access_expires_at'];
    final time = expires is String ? DateTime.tryParse(expires) : null;
    if (access is! String ||
        access.trim().isEmpty ||
        refresh is! String ||
        refresh.trim().isEmpty ||
        time == null ||
        !time.isUtc ||
        access.contains(RegExp(r'\s'))) {
      throw const VibicProblem('Сервер вернул неверные данные сессии.');
    }
    return _Tokens(access, refresh, time);
  }

  final String access;
  final String refresh;
  final DateTime expiresAt;

  bool get expiresSoon =>
      !expiresAt.isAfter(DateTime.now().add(const Duration(seconds: 30)));
}

class VibicApi {
  VibicApi({
    this.historyCache,
    Uri? baseUrl,
    http.Client? client,
    FlutterSecureStorage storage = const FlutterSecureStorage(),
    VibicSocketConnector? socketConnector = _connectVibicSocket,
  }) : _endpoint = !kReleaseMode && baseUrl != null
           ? baseUrl
           : _buildEndpoint(),
       _client = client ?? http.Client(),
       _storage = storage,
       _socketConnector = socketConnector;

  final HistoryCache? historyCache;
  final Uri? _endpoint;

  Uri get _baseUrl =>
      _endpoint ??
      (throw const VibicProblem('В этой сборке не настроен адрес сервера.'));
  final http.Client _client;
  final FlutterSecureStorage _storage;
  final VibicSocketConnector? _socketConnector;
  final sessionExpired = ValueNotifier(false);
  int _sessionGeneration = 0;
  int get sessionGeneration => _sessionGeneration;
  String? _accountId;
  ({Uri server, String account, int generation})? get activeSession {
    final id = _accountId;
    if (id == null || id.isEmpty || _tokens == null || sessionExpired.value)
      return null;
    return (server: _baseUrl, account: id, generation: _sessionGeneration);
  }

  _Tokens? _tokens;
  Future<_Tokens>? _refreshing;

  String get _storageKey => 'vibic.refresh.$_baseUrl';

  bool get hasRealtime => _endpoint != null && _socketConnector != null;
  bool get secureTransport => _endpoint?.scheme == 'https';
  bool get testStand => _endpoint?.toString() == internalV2Url;
  bool get temporarySession => testStand && !Platform.isAndroid;

  Future<void> checkStand() async {
    if (!temporarySession) return;
    final response = await _request('GET', '/health');
    if (response['status'] != 'ok') {
      throw const VibicProblem(
        'Тестовый сервер пока не готов. Повторите попытку.',
      );
    }
  }

  Future<WebSocket?> openRealtime({required bool Function() connecting}) async {
    final connect = _socketConnector;
    if (connect == null) return null;
    final result = await authorized('POST', '/realtime/ticket');
    if (!connecting()) return null;
    final ticket = result['ticket'];
    if (ticket is! String || ticket.isEmpty) {
      throw const VibicProblem('Сервер не выдал тикет для чата.');
    }
    final url = _baseUrl.replace(
      scheme: _baseUrl.scheme == 'https' ? 'wss' : 'ws',
      path: _baseUrl.path.replaceFirst(RegExp(r'/$'), '') + '/ws',
      queryParameters: {'ticket': ticket},
    );
    return connect(url);
  }

  Future<SmsChallenge> sendCode(String phone) async {
    final json = await _request(
      'POST',
      '/auth/send-code',
      body: {'phone': phone},
    );
    return SmsChallenge.fromJson(json);
  }

  Future<VibicJson> verifyCode({
    required String phone,
    required String code,
    required TargetPlatform platform,
  }) async {
    final generation = _sessionGeneration;
    final isIOS = platform == TargetPlatform.iOS;
    final json = await _request(
      'POST',
      '/auth/verify-code',
      body: {
        'phone': phone,
        'code': code,
        'device_name': isIOS ? 'iPhone' : 'Android',
        'platform': isIOS ? 'ios' : 'android',
      },
    );
    final user = _profile(json['user']);
    final id = user['id'];
    if (id is! String || id.isEmpty)
      throw const VibicProblem('Не удалось определить аккаунт.');
    final tokens = _Tokens.fromJson(json);
    if (generation != _sessionGeneration)
      throw const VibicProblem('Войдите снова.', status: 401);
    _sessionGeneration++;
    _refreshing = null;
    _accountId = null;
    _tokens = null;
    await _saveTokens(tokens);
    await _bindAccount(user);
    sessionExpired.value = false;
    return user;
  }

  Future<void> _bindAccount(VibicJson user) async {
    final generation = _sessionGeneration;
    final id = user['id'];
    _accountId = id is String && id.isNotEmpty ? id : null;
    if (_accountId != null) {
      await historyCache?.bind(_baseUrl, _accountId!);
    } else {
      await historyCache?.close();
    }
    _checkSession(generation);
  }

  Future<VibicJson?> restoreSession() async {
    if (_endpoint == null) return null;
    final generation = _sessionGeneration;
    try {
      if (_tokens == null) {
        if (temporarySession) return null;
        final refresh = await _credentialAction(
          () => _storage.read(key: _storageKey),
        );
        if (generation != _sessionGeneration) return null;
        if (refresh == null) {
          await historyCache?.erase(_baseUrl);
          return null;
        }
        await _refresh(refresh);
      }
      final user = await getProfile();
      await _bindAccount(user);
      return user;
    } on VibicProblem catch (error) {
      if (error.status == 401) return null;
      rethrow;
    } on PlatformException {
      throw const VibicProblem('Не удалось открыть сохранённую сессию.');
    }
  }

  VibicJson _profile(Object? data) {
    const error = VibicProblem('Сервер вернул неверные данные профиля.');
    if (data is! VibicJson) throw error;
    for (final key in [
      'id',
      'first_name',
      'last_name',
      'username',
      'phone',
      'bio',
    ]) {
      if (data[key] != null && data[key] is! String) throw error;
    }
    final avatar = data['avatar'];
    if (avatar != null && (avatar is! VibicJson || avatar['id'] is! String))
      throw error;
    return data;
  }

  Future<VibicJson> getProfile() async =>
      _profile(await authorized('GET', '/me'));

  Future<VibicJson> completeRegistration(String name) =>
      updateProfile({'first_name': name});

  Future<VibicJson> updateProfile(VibicJson changes) async {
    final generation = _sessionGeneration;
    final user = await authorized('PATCH', '/me', body: changes);
    _checkSession(generation);
    _profile(user);
    final tokens = user['tokens'];
    if (tokens != null && tokens is! VibicJson)
      throw const VibicProblem('Сервер вернул неверные данные сессии.');
    if (tokens is VibicJson) await _saveTokens(_Tokens.fromJson(tokens));
    return user;
  }

  Future<String> uploadAvatar(Uint8List bytes) => _uploadMedia(
    const MediaMetadata(MediaKind.avatar),
    bytes.length,
    () => Stream.value(bytes),
    _sessionGeneration,
  );

  Future<SmsChallenge> sendDeletionCode() async {
    final json = await authorized('POST', '/me/deletion/send-code');
    return SmsChallenge.fromJson(json);
  }

  Future<void> deleteAccount(String code) async {
    if (!RegExp(r'^[0-9]{6}$').hasMatch(code)) {
      throw const VibicProblem('Введите шестизначный код из SMS.');
    }
    await authorized(
      'POST',
      '/me/deletion',
      body: {'code': code},
      expectedStatuses: const {204},
    );
    await _expireSession();
  }

  Future<void> signOut() async {
    await authorized('POST', '/auth/logout');
    await _expireSession();
  }

  Future<void> revokeRealtimeSession() => _expireSession();

  void _checkSession(int generation) {
    if (generation != _sessionGeneration || _tokens == null) {
      throw const VibicProblem('Войдите снова.', status: 401);
    }
  }

  Future<VibicJson> authorized(
    String method,
    String path, {
    VibicJson? body,
    Map<String, String>? query,
    Set<int>? expectedStatuses,
    UploadCancellation? cancellation,
  }) async {
    final generation = _sessionGeneration;
    var tokens = _tokens;
    if (tokens == null) {
      throw const VibicProblem('Войдите снова.', status: 401);
    }
    if (tokens.expiresSoon) tokens = await _refresh(tokens.refresh);
    Future<VibicJson> send(_Tokens active) async {
      _checkSession(generation);
      cancellation?.check();
      final response = await _request(
        method,
        path,
        body: body,
        query: query,
        access: active.access,
        expectedStatuses: expectedStatuses,
      );
      // A successful response can arrive after logout or a WebSocket revocation.
      _checkSession(generation);
      return response;
    }

    try {
      return await send(tokens);
    } on VibicProblem catch (error) {
      if (error.status != 401 || generation != _sessionGeneration) rethrow;
      final current = _tokens;
      if (current == null) rethrow;
      if (error.code == 'token_expired' || current.access != tokens.access) {
        final next = current.access != tokens.access
            ? current
            : await _refresh(current.refresh);
        try {
          return await send(next);
        } on VibicProblem catch (retryError) {
          if (retryError.status == 401 && identical(_tokens, next)) {
            await _expireSession();
          }
          rethrow;
        }
      }
      await _expireSession();
      rethrow;
    }
  }

  Future<void> _credentialTail = Future.value();

  // A delayed write must finish before logout deletes its refresh token.
  Future<T> _credentialAction<T>(Future<T> Function() action) {
    final result = _credentialTail.then((_) => action());
    _credentialTail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _saveTokens(_Tokens tokens) {
    final generation = _sessionGeneration;
    return _credentialAction(() async {
      const expired = VibicProblem('Войдите снова.', status: 401);
      if (generation != _sessionGeneration) throw expired;
      try {
        if (!temporarySession)
          await _storage.write(key: _storageKey, value: tokens.refresh);
      } on PlatformException {
        throw const VibicProblem('Не удалось сохранить сессию на устройстве.');
      }
      if (generation != _sessionGeneration) throw expired;
      _tokens = tokens;
    });
  }

  Future<void> _expireSession() {
    _sessionGeneration++;
    _accountId = null;
    _tokens = null;
    _refreshing = null;
    final cleanup = _credentialAction(() async {
      try {
        if (!temporarySession) await _storage.delete(key: _storageKey);
      } finally {
        await historyCache?.erase(_baseUrl);
      }
    });
    sessionExpired.value = true;
    return cleanup;
  }

  Future<_Tokens> _refresh(String refresh) {
    final pending = _refreshing;
    if (pending != null) return pending;
    final generation = _sessionGeneration;
    return _refreshing = _rotate(refresh).whenComplete(() {
      if (generation == _sessionGeneration) _refreshing = null;
    });
  }

  Future<_Tokens> _rotate(String refresh) async {
    final generation = _sessionGeneration;
    try {
      final json = await _request(
        'POST',
        '/auth/refresh',
        body: {'refresh_token': refresh},
      );
      if (generation != _sessionGeneration) {
        throw const VibicProblem('Войдите снова.', status: 401);
      }
      final tokens = _Tokens.fromJson(json);
      await _saveTokens(tokens);
      return tokens;
    } on VibicProblem catch (error) {
      if (error.status == 401 && generation == _sessionGeneration) {
        await _expireSession();
      }
      rethrow;
    }
  }

  Future<VibicJson> _request(
    String method,
    String path, {
    VibicJson? body,
    Map<String, String>? query,
    String? access,
    Set<int>? expectedStatuses,
  }) async {
    final uri = _baseUrl.replace(
      path: _baseUrl.path.replaceFirst(RegExp(r'/$'), '') + path,
      queryParameters: query,
    );
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(method, uri, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers['Accept'] = 'application/json, application/problem+json';
    if (access != null) request.headers['Authorization'] = 'Bearer $access';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 12));
    } on TimeoutException {
      abort.complete();
      throw const VibicProblem(
        'Сервер долго не отвечает. Повторите попытку.',
        connectionFailed: true,
      );
    } on http.ClientException {
      throw const VibicProblem(
        'Не удалось связаться с сервером.',
        connectionFailed: true,
      );
    }
    VibicJson? json;
    try {
      if (response.bodyBytes.isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is VibicJson) json = decoded;
      }
    } on FormatException {
      // A proxy may return an error page instead of a JSON problem.
    }
    final status = response.statusCode;
    if (status >= 200 &&
        status < 300 &&
        expectedStatuses != null &&
        !expectedStatuses.contains(status)) {
      throw VibicProblem(
        'Сервер не подтвердил выполнение операции.',
        status: status,
      );
    }
    if (status == 204) return const {};
    if (status >= 200 && status < 300 && json != null) return json;
    final code = json?['code']?.toString();
    final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
    final message = switch (code) {
      'sanctioned' when status == 403 =>
        Sanction.parse(json?['sanction'])?.message ??
            'Доступ ограничен. Сервер не передал подробности.',
      'idempotency_conflict' =>
        'Сервер уже принял другой запрос с этим идентификатором.',
      'owner_must_transfer' => 'Сначала передайте права владельца.',
      'group_full' => 'В сообществе больше нет свободных мест.',
      'invite_expired' => 'Срок приглашения истёк.',
      'invite_revoked' ||
      'invite_exhausted' ||
      'invite_declined' ||
      'chat_unavailable' => 'Приглашение больше не действует.',
      'username_taken' => 'Этот username уже занят.',
      'media_blocked' => 'Файл заблокирован',
      'file_too_large' => 'Файл превышает допустимый размер.',
      'unsupported_file_type' => 'Этот формат файла не поддерживается.',
      'invalid_code' =>
        testStand
            ? 'Сервер отклонил тестовый код.'
            : 'Неверный код. Проверьте SMS.',
      'code_expired' => 'Срок действия кода истёк. Запросите новый.',
      'phone_not_supported' => 'Этот номер не поддерживается.',
      'blocked_by_me' ||
      'blocked_by_peer' => 'Отправка сообщений в этот чат недоступна.',
      _ when status == 401 => 'Сессия завершилась. Войдите снова.',
      _ when status == 429 && retryAfter != null =>
        'Повторите попытку через $retryAfter сек.',
      _ when status == 429 => 'Слишком много запросов. Попробуйте позже.',
      _ when status == 404 => 'Запрошенные данные не найдены.',
      _ when status == 422 => 'Проверьте введённые данные.',
      _ => 'Сервер не смог выполнить запрос.',
    };
    throw VibicProblem(
      message,
      status: status,
      code: code,
      retryAfter: retryAfter,
    );
  }
}
