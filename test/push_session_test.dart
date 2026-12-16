import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/firebase_push_device.dart';
import 'package:vibic_flutter_preview/push_session.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

const _id = '0199a1e2-9c3d-7a4b-8e5f-6a7b8c9d0e01';
const _message = {
  'type': 'message',
  'chat_id': _id,
  'message_id': '0199a6b3-7c41-7e10-9a3f-1c2d3e4f5a6b',
};

class _Device implements PushDevice {
  bool available = true;
  bool permission = true;
  bool prompted = false;
  String? current = 'test-one';
  int tokenReads = 0;
  Completer<String>? delayed;
  final reads = Completer<void>();
  VibicJson? initial;
  final changes = StreamController<String>.broadcast(sync: true);
  final arrivals = StreamController<VibicJson>.broadcast(sync: true);
  final taps = StreamController<VibicJson>.broadcast(sync: true);

  @override
  Future<bool> initialize() async => available;
  @override
  Future<bool> hasPermission({required bool prompt}) async {
    prompted |= prompt;
    return permission;
  }

  @override
  Future<String?> token() async {
    tokenReads++;
    if (!reads.isCompleted) reads.complete();
    return delayed == null ? current : await delayed!.future;
  }

  @override
  Stream<String> get rotations => changes.stream;
  @override
  Stream<VibicJson> get foreground => arrivals.stream;
  @override
  Stream<VibicJson> get opened => taps.stream;
  @override
  Future<VibicJson?> initialMessage() async => initial;
}

class _Server {
  bool push = true;
  final requests = <String>[];
  Completer<void>? put;
  final started = Completer<void>();
  int status = 204;
  int chatStatus = 200;
  String responseId = _id;

  Future<VibicApi> connect({bool tls = true}) async {
    final base = Uri.parse(
      tls ? 'https://test.invalid/v2' : 'http://test.invalid/v2',
    );
    FlutterSecureStorage.setMockInitialValues({'vibic.refresh.$base': 'test'});
    final api = VibicApi(
      baseUrl: base,
      socketConnector: null,
      client: MockClient((req) async {
        http.Response json(VibicJson body) =>
            http.Response(jsonEncode(body), 200);
        switch ('${req.method} ${req.url.path}') {
          case 'POST /v2/auth/refresh':
            return json({
              'access_token': 'mock',
              'refresh_token': 'test',
              'access_expires_at': '2099-01-01T00:00:00Z',
            });
          case 'POST /v2/auth/verify-code':
            return json({
              'user': {'id': 'other'},
              'access_token': 'new',
              'refresh_token': 'fresh',
              'access_expires_at': '2099-01-01T00:00:00Z',
            });
          case 'GET /v2/me':
            return json({'id': 'me'});
          case 'GET /v2/me/settings':
            return json({'push_enabled': push, 'show_preview': false});
          case 'PUT /v2/me/push-token':
            expectSync(req.headers['authorization'], 'Bearer mock');
            final body = jsonDecode(req.body) as VibicJson;
            expectSync(body.keys, unorderedEquals(['provider', 'token']));
            expectSync(body['provider'], 'fcm');
            requests.add('PUT ${body['token']}');
            if (!started.isCompleted) started.complete();
            await put?.future;
            return http.Response('', status);
          case 'DELETE /v2/me/push-token':
            expectSync(req.body, isEmpty);
            requests.add('DELETE');
            return http.Response('', 204);
          case 'GET /v2/chats/$_id':
            if (chatStatus != 200) return http.Response('{}', chatStatus);
            return json({'id': responseId, 'name': 'Allowed', 'type': 'group'});
          default:
            throw StateError('Unexpected operation');
        }
      }),
    );
    await api.restoreSession();
    return api;
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late _Device device;
  late _Server server;
  late VibicApi api;
  late PushSession session;
  final opened = <String>[];
  var syncs = 0;
  Future<void> setup({bool tls = true}) async {
    opened.clear();
    syncs = 0;
    device = _Device();
    server = _Server();
    api = await server.connect(tls: tls);
    session = PushSession(
      api,
      device,
      onOpen: opened.add,
      onSync: () => syncs++,
    );
    addTearDown(() async {
      session.dispose();
      await device.changes.close();
      await device.taps.close();
      await device.arrivals.close();
    });
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  test('Android without GMS skips Firebase initialization', () async {
    const channel = MethodChannel('vibic/push');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'hasGoogleServices');
      return false;
    });
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    expect(await FirebasePushDevice().initialize(), isFalse);
  });

  test(
    'start, resume, rotation, disabled and re-enabled notifications',
    () async {
      await setup();
      await session.start();
      await session.refresh();
      device.changes.add(device.current = 'test-two');
      await flush();
      await session.refresh(enabled: false);
      device.changes.add('ignored');
      await session.refresh(enabled: true, prompt: true);
      expect(server.requests, [
        'PUT test-one',
        'PUT test-two',
        'DELETE',
        'PUT test-two',
      ]);
    },
  );
  test(
    'denied OS permission removes registration without reading a token',
    () async {
      await setup();
      device.permission = false;
      await session.start();
      expect(device.reads.isCompleted, isFalse);
      expect(server.requests, ['DELETE']);
    },
  );
  test('disabled account never prompts or obtains a token', () async {
    await setup();
    server.push = false;
    await session.start();
    expect(device.prompted, isFalse);
    expect(device.reads.isCompleted, isFalse);
    expect(server.requests, ['DELETE']);
  });
  test('HTTP test host never receives a real device token', () async {
    await setup(tls: false);
    await session.start();
    device.changes.add('ignore');
    await flush();
    expect(device.prompted, isFalse);
    expect(server.requests, isEmpty);
  });
  testWidgets(
    'APNs becomes ready without a second permission prompt or a relaunch',
    (tester) async {
      await setup();
      device.current = null;
      await session.start();
      expect(server.requests, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(device.tokenReads, 2);
      device.current = 'ready';
      await tester.pump(const Duration(seconds: 2));
      expect(server.requests, ['PUT ready']);
      await tester.pump(const Duration(seconds: 20));
      expect(device.tokenReads, 3);
    },
  );

  testWidgets('missing APNs token stops retrying and does not unregister', (
    tester,
  ) async {
    await setup();
    device.current = null;
    await session.start();
    for (final seconds in [1, 2, 4, 8, 30]) {
      await tester.pump(Duration(seconds: seconds));
    }
    expect(device.tokenReads, 5);
    expect(server.requests, isEmpty);
    device.current = 'after-resume';
    await session.refresh();
    expect(server.requests, ['PUT after-resume']);
  });

  for (final reason in ['disable', 'rotate', 'logout', 'dispose']) {
    testWidgets('APNs wait is canceled by $reason', (tester) async {
      await setup();
      device.current = null;
      await session.start();
      device.current = 'stale';
      switch (reason) {
        case 'disable':
          await session.refresh(enabled: false);
        case 'rotate':
          device.changes.add('fresh');
        case 'logout':
          await api.revokeRealtimeSession();
        case 'dispose':
          session.dispose();
      }
      await tester.pump(const Duration(seconds: 30));
      expect(device.tokenReads, 1);
      expect(server.requests, switch (reason) {
        'disable' => ['DELETE'],
        'rotate' => ['PUT fresh'],
        _ => <String>[],
      });
    });
  }

  test('a delayed token cannot migrate across a session revocation', () async {
    await setup();
    device.delayed = Completer<String>();
    final started = session.start();
    await device.reads.future;
    await api.revokeRealtimeSession();
    device.delayed!.complete('late');
    await started;
    device.taps.add(_message);
    expect(opened, isEmpty);
    expect(server.requests, isEmpty);
  });
  test(
    'replaced sessions ignore old notification taps, rotations and token reads',
    () async {
      await setup();
      device.delayed = Completer<String>();
      final starting = session.start();
      await device.reads.future;
      await api.verifyCode(
        phone: 'test',
        code: '123456',
        platform: TargetPlatform.android,
      );
      device.delayed!.complete('old');
      await starting;
      device.changes.add('wrong-account');
      device.taps.add(_message);
      device.arrivals.add(_message);
      await flush();
      expect(api.activeSession?.account, 'other');
      expect(server.requests, isEmpty);
      expect(syncs, 0);
      expect(opened, isEmpty);
    },
  );
  test('a late cached token cannot overwrite a newer rotation', () async {
    await setup();
    device.delayed = Completer<String>();
    final started = session.start();
    await device.reads.future;
    device.changes.add('newer');
    device.delayed!.complete('old');
    await started;
    await flush();
    expect(server.requests, ['PUT newer']);
  });
  test('disable waits for in-flight registration before removing it', () async {
    await setup();
    server.put = Completer<void>();
    final started = session.start();
    await server.started.future;
    final stop = session.refresh(enabled: false);
    await flush();
    expect(server.requests, ['PUT test-one']);
    server.put!.complete();
    await Future.wait([started, stop]);
    expect(server.requests, ['PUT test-one', 'DELETE']);
  });
  test('registration retries on resume after a failed request', () async {
    await setup();
    server.status = 503;
    await session.start();
    server.status = 204;
    await session.refresh();
    expect(server.requests, ['PUT test-one', 'PUT test-one']);
  });
  test(
    'cold launch, duplicate tap, invalid payload and foreground sync',
    () async {
      await setup();
      device.initial = _message;
      await session.start();
      device.taps.add(_message);
      device.taps.add({..._message, 'chat_id': '../me', 'message_id': _id});
      device.arrivals.add(_message);
      device.arrivals.add({..._message, 'type': 'other'});
      expect(opened, [_id]);
      expect(syncs, 1);
      device.taps.add({..._message, 'message_id': _id});
      expect(opened, [_id, _id]);
    },
  );
  test(
    'chat must match the tap and still be accessible on the server',
    () async {
      await setup();
      final chats = ChatApi(api);
      expect((await chats.resolveNotification(_id)).serverId, _id);
      server.responseId = 'other';
      await expectLater(
        chats.resolveNotification(_id),
        throwsA(isA<VibicProblem>()),
      );
      server.chatStatus = 404;
      await expectLater(
        chats.resolveNotification(_id),
        throwsA(isA<VibicProblem>().having((e) => e.status, 'status', 404)),
      );
    },
  );
}
