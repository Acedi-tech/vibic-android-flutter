import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/chat_realtime.dart';
import 'package:vibic_flutter_preview/main.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

const _tokens = {
  'access_token': 'access',
  'refresh_token': 'refresh',
  'access_expires_at': '2099-01-01T00:00:00Z',
};

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json'},
);

VibicJson _message(int seq, String content) => {
  'id': 'msg-$seq',
  'chat_id': 'chat-id',
  'seq': seq,
  'event_seq': seq,
  'type': 'text',
  'content': content,
  'is_mine': false,
  'created_at': '2026-12-11T10:00:00Z',
};

VibicJson _change(VibicJson message) => {
  'message_id': message['id'],
  'event_seq': message['event_seq'],
  'deleted': false,
  'message': message,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a live socket still reconciles missed chat previews once a minute',
    (t) async {
      final base = Uri.parse('https://preview.vibic.invalid/v2');
      FlutterSecureStorage.setMockInitialValues({'vibic.refresh.$base': 'old'});
      final socket = _TestWebSocket();
      final api = VibicApi(
        baseUrl: base,
        socketConnector: (_) async => socket,
        client: MockClient(
          (r) async => switch (r.url.path) {
            '/v2/auth/refresh' => _json(_tokens),
            '/v2/me' => _json({'id': 'me'}),
            '/v2/realtime/ticket' => _json({'ticket': 't'}, 201),
            _ => throw StateError(r.url.path),
          },
        ),
      );
      await api.restoreSession();
      final live = ChatRealtime(api);
      final updates = <bool>[];
      live.events.listen((n) {
        if (n is RealtimeSync) updates.add(n.refreshChats);
      });
      live.start();
      await t.pump();
      expect(updates, [true]);
      for (var i = 0; i < 3; i++) {
        await t.pump(const Duration(seconds: 20));
      }
      live.stop();
      live.dispose();
      expect(updates, [true, false, false, true]);
      await t.pump(const Duration(minutes: 1));
      expect(updates, hasLength(4));
    },
  );

  testWidgets(
    'open chat receives live messages and reconciles after a gap and a reconnect',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final base = Uri.parse('https://test.vibic.invalid/v2');
      final storageKey = 'vibic.refresh.$base';
      FlutterSecureStorage.setMockInitialValues({storageKey: 'old'});
      final sockets = <_TestWebSocket>[];
      final sinceRequests = <int>[];
      final history = [_message(1, 'История')];
      final changes = <VibicJson>[];
      var changesUnavailable = false;
      var tickets = 0;
      final api = VibicApi(
        baseUrl: base,
        socketConnector: (uri) async {
          expect(uri.scheme, 'wss');
          expect(uri.path, '/v2/ws');
          expect(uri.queryParameters, {'ticket': 'ticket-$tickets'});
          final socket = _TestWebSocket();
          sockets.add(socket);
          return socket;
        },
        client: MockClient((request) async {
          switch ('${request.method} ${request.url.path}') {
            case 'POST /v2/auth/refresh':
              return _json(_tokens);
            case 'GET /v2/me':
              return _json({'id': 'me', 'first_name': 'Анна'});
            case 'POST /v2/realtime/ticket':
              expect(request.headers['authorization'], 'Bearer access');
              return _json({'ticket': 'ticket-${++tickets}'}, 201);
            case 'GET /v2/chats':
              return _json({
                'items': [
                  if (!request.url.queryParameters.containsKey('type'))
                    {
                      'id': 'chat-id',
                      'type': 'private',
                      'block': 'none',
                      'peer': {'id': 'boris', 'first_name': 'Борис'},
                      'last_event_seq': 1,
                      'created_at': '2026-12-11T10:00:00Z',
                    },
                ],
              });
            case 'GET /v2/chats/chat-id/messages':
              return _json({'items': history});
            case 'GET /v2/chats/chat-id/changes':
              final since = int.parse(request.url.queryParameters['since']!);
              sinceRequests.add(since);
              if (changesUnavailable) return _json({}, 503);
              final page = changes
                  .where((row) => (row['event_seq'] as int) > since)
                  .toList();
              return _json({
                'items': page.take(1).toList(),
                'has_more': page.length > 1,
              });
            default:
              throw StateError('Unexpected request ${request.url.path}');
          }
        }),
      );
      await tester.pumpWidget(VibicApp(api: api));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Борис'));
      await tester.pumpAndSettle();
      expect(sockets.single.pingInterval, const Duration(seconds: 25));
      expect(sinceRequests, contains(1));

      sockets.single.emit('presence', {
        'user_id': 'other',
        'online': true,
        'last_seen_at': null,
      });
      await tester.pumpAndSettle();
      expect(find.text('в сети'), findsNothing);
      sockets.single.emit('presence', {
        'user_id': 'boris',
        'online': true,
        'last_seen_at': null,
      });
      await tester.pumpAndSettle();
      expect(find.text('в сети'), findsOneWidget);
      await tester.tap(find.text('Борис'));
      await tester.pumpAndSettle();
      expect(find.text('В сети'), findsOneWidget);
      sockets.single.emit('presence', {
        'user_id': 'boris',
        'online': false,
        'last_seen_at': null,
      });
      await tester.pumpAndSettle();
      expect(find.text('В сети'), findsNothing);
      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      expect(find.text('в сети'), findsNothing);
      await tester.enterText(find.byType(TextField), 'test');
      await tester.enterText(find.byType(TextField), 'test edit');
      expect(sockets.single.writes, [
        {
          'type': 'typing',
          'payload': {'chat_id': 'chat-id'},
        },
      ]);
      await tester.pump(const Duration(seconds: 3));
      await tester.enterText(find.byType(TextField), 'test again');
      await tester.enterText(find.byType(TextField), '');
      expect(sockets.single.writes, hasLength(2));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      // Leave the route open without navigating or reloading.
      await tester.pump(const Duration(seconds: 31));
      final second = _message(2, 'Живое сообщение');
      changes.add(_change(second));
      sockets.single.emit('message.new', {'message': second});
      await tester.pumpAndSettle();
      expect(find.text('Живое сообщение'), findsOneWidget);

      // Both the latest frame and its duplicate can arrive before the missing one.
      final third = _message(3, 'Пропуск между кадрами');
      final fourth = _message(4, 'Кадр после пропуска');
      changes.addAll([_change(third), _change(fourth)]);
      changesUnavailable = true;
      sockets.single.emit('message.new', {'message': fourth});
      sockets.single.emit('message.new', {'message': fourth});
      await tester.pumpAndSettle();
      expect(find.text('Кадр после пропуска'), findsOneWidget);
      expect(find.text('Пропуск между кадрами'), findsNothing);
      changesUnavailable = false;
      await tester.pump(const Duration(seconds: 20));
      await tester.pumpAndSettle();
      expect(find.text('Пропуск между кадрами'), findsOneWidget);
      expect(find.text('Кадр после пропуска'), findsOneWidget);
      expect(sinceRequests, containsAllInOrder([2, 3]));

      sockets.single.disconnect(1006);
      await tester.pumpAndSettle();
      changes.add(_change(_message(5, 'Пришло без сокета')));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(sockets, hasLength(2));
      expect(tickets, 2);
      expect(find.text('Пришло без сокета'), findsOneWidget);

      final edited = {...fourth, 'event_seq': 6, 'content': 'Изменённый текст'};
      sockets.last.emit('message.edited', {'message': edited});
      sockets.last.emit('message.deleted', {
        'chat_id': 'chat-id',
        'event_seq': 7,
        'message_id': 'msg-3',
      });
      await tester.pumpAndSettle();
      expect(find.text('Кадр после пропуска'), findsNothing);
      expect(find.text('Изменённый текст'), findsOneWidget);
      expect(find.text('Пропуск между кадрами'), findsNothing);

      sockets.last.disconnect(4401);
      await tester.pumpAndSettle();
      expect(find.text('Вход в Vibic'), findsOneWidget);
      expect(await const FlutterSecureStorage().read(key: storageKey), isNull);
      await tester.pump(const Duration(seconds: 40));
      expect(tickets, 2);
    },
  );

  for (final close in ['4401', 'session.revoked', 'replaced session']) {
    test('native socket delivers delayed frames then handles $close', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final base = Uri.parse('http://127.0.0.1:${server.port}/v2');
      FlutterSecureStorage.setMockInitialValues({'vibic.refresh.$base': 'old'});
      final accepted = Completer<WebSocket>();
      server.listen((request) async {
        expect(request.uri.path, '/v2/ws');
        expect(request.uri.queryParameters, {'ticket': 'native'});
        accepted.complete(await WebSocketTransformer.upgrade(request));
      });
      addTearDown(() => server.close(force: true));
      final api = VibicApi(
        baseUrl: base,
        client: MockClient(
          (request) async => switch (request.url.path) {
            '/v2/auth/refresh' => _json(_tokens),
            '/v2/me' => _json({'id': 'one', 'first_name': 'Анна'}),
            '/v2/auth/verify-code' => _json({
              ..._tokens,
              'refresh_token': 'new-refresh',
              'user': {'id': 'two'},
            }),
            '/v2/realtime/ticket' => _json({'ticket': 'native'}, 201),
            _ => throw StateError(request.url.path),
          },
        ),
      );
      await api.restoreSession();
      final realtime = ChatRealtime(api);
      addTearDown(realtime.dispose);
      final connected = realtime.events.firstWhere(
        (e) => e is RealtimeSync && e.refreshChats,
      );
      final frame = realtime.events.where((e) => e is RealtimeFrame).first;
      HttpOverrides.runWithHttpOverrides(
        realtime.start,
        _LoopbackHttpOverrides(),
      );
      final peer = await accepted.future.timeout(const Duration(seconds: 5));
      addTearDown(() => peer.close());
      await connected.timeout(const Duration(seconds: 5));
      peer.add(
        jsonEncode({
          'type': 'message.new',
          'payload': {'message': _message(2, 'Доставлено')},
        }),
      );
      final event =
          await frame.timeout(const Duration(seconds: 5)) as RealtimeFrame;
      expect(event.message?['content'], 'Доставлено');
      final ended = Completer<void>();
      void expired() {
        if (api.sessionExpired.value && !ended.isCompleted) ended.complete();
      }

      api.sessionExpired.addListener(expired);
      addTearDown(() => api.sessionExpired.removeListener(expired));
      if (close == 'replaced session') {
        await api.verifyCode(
          phone: 'test',
          code: '123456',
          platform: TargetPlatform.android,
        );
      }
      if (close != '4401') {
        peer.add(
          jsonEncode({
            'type': 'session.revoked',
            'payload': {'reason': 'logout'},
          }),
        );
      }
      await peer.close(4401).timeout(const Duration(seconds: 5));
      if (close == 'replaced session') {
        await Future<void>.delayed(Duration.zero);
        expect(api.activeSession?.account, 'two');
        expect(api.sessionExpired.value, isFalse);
      } else {
        await ended.future.timeout(const Duration(seconds: 5));
        expect(api.activeSession, isNull);
        expect(await api.restoreSession(), isNull);
      }
      expect(
        await const FlutterSecureStorage().read(key: 'vibic.refresh.$base'),
        close == 'replaced session' ? 'new-refresh' : null,
      );
    });
  }
}

class _LoopbackHttpOverrides extends HttpOverrides {}

class _TestWebSocket extends Stream<dynamic> implements WebSocket {
  final _frames = StreamController<dynamic>();
  final writes = <VibicJson>[];
  @override
  void add(dynamic data) => writes.add(jsonDecode(data as String) as VibicJson);

  @override
  Duration? pingInterval;

  @override
  int? closeCode;

  void emit(String type, VibicJson payload) {
    _frames.add(jsonEncode({'type': type, 'payload': payload}));
  }

  void disconnect(int code) {
    closeCode = code;
    unawaited(_frames.close());
  }

  @override
  Future<void> close([int? code, String? reason]) {
    if (!_frames.isClosed) disconnect(code ?? 1000);
    return Future.value();
  }

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _frames.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
