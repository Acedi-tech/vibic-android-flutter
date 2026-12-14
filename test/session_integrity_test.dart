import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

final _server = Uri.parse('https://account.invalid/v2');
final _key = 'vibic.refresh.$_server';
const _credentials = {
  'access_token': 'valid',
  'refresh_token': 'rotated',
  'access_expires_at': '2099-01-01T00:00:00Z',
};
http.Response _json(Object value, [int status = 200]) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json'},
);

class _SlowStore extends FlutterSecureStorage {
  final started = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> write({
    required String key,
    required String? value,
    Object? iOptions,
    Object? aOptions,
    Object? lOptions,
    Object? webOptions,
    Object? mOptions,
    Object? wOptions,
  }) async {
    started.complete();
    await release.future;
    await super.write(key: key, value: value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({_key: 'initial'}));

  test(
    'revocation during secure write cannot restore the old session',
    () async {
      final store = _SlowStore();
      final api = VibicApi(
        baseUrl: _server,
        storage: store,
        client: MockClient((r) async {
          expect(r.url.path, '/v2/auth/refresh');
          return _json(_credentials);
        }),
      );
      final loading = api.restoreSession();
      await store.started.future;
      final logout = api.revokeRealtimeSession();
      expect(api.sessionExpired.value, isTrue);
      store.release.complete();
      expect(await loading, isNull);
      await logout;
      expect(await store.read(key: _key), isNull);
      expect(api.activeSession, isNull);
      await expectLater(api.getProfile(), throwsA(isA<VibicProblem>()));
    },
  );

  test('a delayed SMS response cannot recreate an expired session', () async {
    final started = Completer<void>();
    final lateReply = Completer<http.Response>();
    final api = VibicApi(
      baseUrl: _server,
      client: MockClient((r) {
        started.complete();
        return lateReply.future;
      }),
    );
    final login = api.verifyCode(
      phone: '+70000000000',
      code: '000000',
      platform: TargetPlatform.android,
    );
    await started.future;
    await api.revokeRealtimeSession();
    lateReply.complete(
      _json({
        ..._credentials,
        'user': {'id': 'old'},
      }),
    );
    await expectLater(login, throwsA(isA<VibicProblem>()));
    expect(await const FlutterSecureStorage().read(key: _key), isNull);
  });

  test(
    'concurrent token expiration performs one rotation for both requests',
    () async {
      var refreshes = 0;
      var reads = 0;
      final gate = Completer<void>();
      final api = VibicApi(
        baseUrl: _server,
        client: MockClient((r) async {
          if (r.url.path.endsWith('/refresh')) {
            refreshes++;
            if (refreshes > 1) await gate.future;
            return _json({..._credentials, 'access_token': 'token-$refreshes'});
          }
          if (r.url.path.endsWith('/me')) return _json({'id': 'me'});
          if (r.headers['authorization'] == 'Bearer token-1') {
            if (++reads == 2) gate.complete();
            return _json({'code': 'token_expired'}, 401);
          }
          expect(r.headers['authorization'], 'Bearer token-2');
          return _json({'ok': true});
        }),
      );
      await api.restoreSession();
      final results = await Future.wait([
        api.authorized('GET', '/a'),
        api.authorized('GET', '/b'),
      ]);
      expect(results.every((e) => e['ok'] == true), isTrue);
      expect(refreshes, 2);
    },
  );

  test('invalid code parameters never create a broken OTP screen', () async {
    for (final payload in [
      {'retry_after': -1, 'code_length': 6},
      {'retry_after': 60, 'code_length': -1},
      {'retry_after': 60, 'code_length': 10000},
      {'retry_after': null, 'code_length': 6},
    ]) {
      final api = VibicApi(
        baseUrl: _server,
        client: MockClient((_) async => _json(payload, 202)),
      );
      await expectLater(
        api.sendCode('+70000000000'),
        throwsA(isA<VibicProblem>()),
      );
    }
  });

  test(
    'malformed credentials or profile cannot replace saved tokens',
    () async {
      for (final bad in [
        {'access_token': ''},
        {'access_token': 'not valid'},
        {'refresh_token': false},
        {'access_expires_at': 'invalid'},
        {
          'user': {'id': 42},
        },
        {
          'user': {'id': 'x', 'avatar': 1},
        },
      ]) {
        final api = VibicApi(
          baseUrl: _server,
          client: MockClient(
            (_) async => _json({
              ..._credentials,
              'user': {'id': 'me'},
              ...bad,
            }),
          ),
        );
        await expectLater(
          api.verifyCode(
            phone: '+70000000000',
            code: '000000',
            platform: TargetPlatform.iOS,
          ),
          throwsA(isA<VibicProblem>()),
        );
        expect(await const FlutterSecureStorage().read(key: _key), 'initial');
      }
    },
  );
}
