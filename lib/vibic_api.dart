import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

typedef VibicJson = Map<String, dynamic>;

const vibicApiUrl = String.fromEnvironment(
  'VIBIC_API_URL',
  defaultValue: 'http://176.123.162.135:8080/v2',
);

class VibicProblem implements Exception {
  const VibicProblem(this.message, {this.status, this.code, this.retryAfter});

  final String message;
  final int? status;
  final String? code;
  final int? retryAfter;
}

class SmsChallenge {
  const SmsChallenge({required this.retryAfter, required this.codeLength});

  final int retryAfter;
  final int codeLength;
}

class _Tokens {
  _Tokens.fromJson(VibicJson json)
    : access = json['access_token'] as String,
      refresh = json['refresh_token'] as String,
      expiresAt = DateTime.parse(json['access_expires_at'] as String);

  final String access;
  final String refresh;
  final DateTime expiresAt;

  bool get expiresSoon =>
      !expiresAt.isAfter(DateTime.now().add(const Duration(seconds: 30)));
}

class VibicApi {
  VibicApi({
    Uri? baseUrl,
    http.Client? client,
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _baseUrl = baseUrl ?? Uri.parse(vibicApiUrl),
       _client = client ?? http.Client(),
       _storage = storage;

  final Uri _baseUrl;
  final http.Client _client;
  final FlutterSecureStorage _storage;
  final sessionExpired = ValueNotifier(false);
  _Tokens? _tokens;
  Future<_Tokens>? _refreshing;

  String get _storageKey => 'vibic.refresh.$_baseUrl';

  Future<SmsChallenge> sendCode(String phone) async {
    final json = await _request(
      'POST',
      '/auth/send-code',
      body: {'phone': phone},
    );
    return SmsChallenge(
      retryAfter: json['retry_after'] as int,
      codeLength: json['code_length'] as int,
    );
  }

  Future<VibicJson> verifyCode({
    required String phone,
    required String code,
    required TargetPlatform platform,
  }) async {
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
    final user = json['user'] as VibicJson;
    await _saveTokens(_Tokens.fromJson(json));
    sessionExpired.value = false;
    return user;
  }

  Future<VibicJson?> restoreSession() async {
    try {
      if (_tokens == null) {
        final refresh = await _storage.read(key: _storageKey);
        if (refresh == null) return null;
        await _refresh(refresh);
      }
      return await authorized('GET', '/me');
    } on VibicProblem catch (error) {
      if (error.status == 401) return null;
      rethrow;
    } on PlatformException {
      throw const VibicProblem('Не удалось открыть сохранённую сессию.');
    }
  }

  Future<VibicJson> completeRegistration(String name) async {
    final user = await authorized('PATCH', '/me', body: {'first_name': name});
    final tokens = user['tokens'] as VibicJson?;
    if (tokens != null) await _saveTokens(_Tokens.fromJson(tokens));
    return user;
  }

  Future<void> signOut() async {
    await authorized('POST', '/auth/logout');
    await _expireSession();
  }

  Future<VibicJson> authorized(
    String method,
    String path, {
    VibicJson? body,
    Map<String, String>? query,
  }) async {
    var tokens = _tokens;
    if (tokens == null) {
      throw const VibicProblem('Войдите снова.', status: 401);
    }
    if (tokens.expiresSoon) tokens = await _refresh(tokens.refresh);
    try {
      return await _request(
        method,
        path,
        body: body,
        query: query,
        access: tokens.access,
      );
    } on VibicProblem catch (error) {
      if (error.status != 401) rethrow;
      final current = _tokens;
      if (current == null) rethrow;
      if (error.code == 'token_expired' || current.access != tokens.access) {
        final next = current.access != tokens.access
            ? current
            : await _refresh(current.refresh);
        try {
          return await _request(
            method,
            path,
            body: body,
            query: query,
            access: next.access,
          );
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

  Future<void> _saveTokens(_Tokens tokens) async {
    _tokens = tokens;
    try {
      await _storage.write(key: _storageKey, value: tokens.refresh);
    } on PlatformException {
      throw const VibicProblem('Не удалось сохранить сессию на устройстве.');
    }
  }

  Future<void> _expireSession() async {
    _tokens = null;
    try {
      await _storage.delete(key: _storageKey);
    } finally {
      sessionExpired.value = true;
    }
  }

  Future<_Tokens> _refresh(String refresh) =>
      _refreshing ??= _rotate(refresh).whenComplete(() => _refreshing = null);

  Future<_Tokens> _rotate(String refresh) async {
    try {
      final json = await _request(
        'POST',
        '/auth/refresh',
        body: {'refresh_token': refresh},
      );
      final tokens = _Tokens.fromJson(json);
      await _saveTokens(tokens);
      return tokens;
    } on VibicProblem catch (error) {
      if (error.status == 401) await _expireSession();
      rethrow;
    }
  }

  Future<VibicJson> _request(
    String method,
    String path, {
    VibicJson? body,
    Map<String, String>? query,
    String? access,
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
      throw const VibicProblem('Сервер долго не отвечает. Повторите попытку.');
    } on http.ClientException {
      throw const VibicProblem('Не удалось связаться с сервером.');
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
    if (status == 204) return const {};
    if (status >= 200 && status < 300 && json != null) return json;
    final code = json?['code']?.toString();
    final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
    final message = switch (code) {
      'invalid_code' => 'Неверный код. Проверьте SMS.',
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
