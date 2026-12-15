import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/chat_recording.dart';
import 'package:vibic_flutter_preview/main.dart';
import 'package:vibic_flutter_preview/chat_realtime.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

const channel = {
  'id': 'public',
  'type': 'channel',
  'username': 'hiking',
  'name': 'Горные маршруты',
  'subscriber_count': 8,
  'avatar': null,
  'is_subscribed': false,
};
http.Response json(Object data, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  status,
  headers: {'content-type': 'application/json'},
);
VibicApi makeApi(MockClientHandler handler) {
  final uri = Uri.parse('https://vibes.invalid/v2');
  FlutterSecureStorage.setMockInitialValues({'vibic.refresh.$uri': 'old'});
  return VibicApi(
    baseUrl: uri,
    socketConnector: null,
    client: MockClient((r) async {
      switch (r.url.path) {
        case '/v2/auth/refresh':
          return json({
            'access_token': 'access',
            'refresh_token': 'refresh',
            'access_expires_at': '2099-01-01T00:00:00Z',
          });
        case '/v2/me':
          return json({'id': 'me', 'first_name': 'Имя'});
        case '/v2/chats':
          return json({'items': [], 'next_cursor': null});
      }
      return handler(r);
    }),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const result = {
    'items': [channel],
    'next_cursor': null,
  };
  final fails = throwsA(isA<VibicProblem>());
  test('join confirms the actual role, leave requires 204 and invalidates older reads', () async {
    final late = Completer<http.Response>();
    final started = Completer<void>();
    var calls = 0;
    final api = makeApi((r) async {
      if (r.method == 'GET') {
        if (calls == 0) return json({...channel, 'my_role': null});
        started.complete();
        return late.future;
      }
      expect(r.url.path, '/v2/chats/public/membership');
      expect(r.bodyBytes, isEmpty);
      calls++;
      if (r.method == 'PUT') return json({...channel, 'my_role': 'subscriber'});
      expect(r.method, 'DELETE');
      if (calls == 2) return json({'code': 'owner_must_transfer'}, 409);
      if (calls == 3) return json({});
      return http.Response('', 204);
    });
    await api.restoreSession();
    final chats = ChatApi(api);
    final guest = await chats.openChannel('public');
    await expectLater(chats.leaveChat(guest), fails);
    final member = await chats.joinChannel(guest);
    expect(member.isGuest, isFalse);
    expect(member.canSend, isFalse);
    await expectLater(chats.leaveChat(member), fails);
    await expectLater(chats.leaveChat(member), fails);
    final pending = chats.getChat('public');
    await started.future;
    await chats.leaveChat(member);
    late.complete(json({...channel, 'my_role': 'admin'}));
    await expectLater(pending, fails);
    expect(calls, 4);
  });

  test('a duplicate tap, wrong confirmation or late join after removal grants no access', () async {
    final replies = [
      {...channel, 'my_role': null},
      {...channel, 'id': 'other', 'my_role': 'admin'},
      {...channel, 'type': 'group', 'my_role': 'admin'},
      {...channel, 'my_role': 'member'},
    ];
    final delayed = Completer<http.Response>();
    var puts = 0;
    final api = makeApi((r) async {
      if (r.method == 'GET') return json({...channel, 'my_role': null});
      puts++;
      if (replies.isNotEmpty) return json(replies.removeAt(0));
      return delayed.future;
    });
    await api.restoreSession();
    final chats = ChatApi(api);
    final guest = await chats.openChannel('public');
    for (var i = 0; i < 4; i++) {
      await expectLater(chats.joinChannel(guest), fails);
    }
    final pending = chats.joinChannel(guest);
    await expectLater(chats.joinChannel(guest), fails);
    chats.observe(
      const RealtimeFrame('chat.removed', {
        'chat_id': 'public',
        'reason': 'channel_banned',
      }),
    );
    delayed.complete(json({...channel, 'my_role': 'owner'}));
    await expectLater(pending, fails);
    expect(puts, 5);
  });

  test('channel matches are read only until GET confirms the role', () async {
    Object? role;
    final api = makeApi((r) async {
      if (r.url.path == '/v2/channels/search') {
        expect(r.url.queryParameters, {'q': '@hiking'});
        return json(result);
      }
      expect(r.url.path, '/v2/chats/public');
      return json({...channel, 'my_role': role});
    });
    await api.restoreSession();
    final chats = ChatApi(api);
    final hit = (await chats.searchChannels(' @hiking ')).single;
    expect(hit.canSend, isFalse);
    expect(hit.isGuest, isTrue);
    for (final value in [null, 'subscriber', 'admin', 'owner']) {
      role = value;
      final detail = await chats.openChannel('public');
      expect(detail.canSend, value == 'admin' || value == 'owner');
      expect(detail.isGuest, value == null);
    }
    role = 'unknown';
    await expectLater(chats.openChannel('public'), fails);
  });
  test(
    'invalid search, duplicate or non-channel hits never grant access',
    () async {
      final pages = [
        {
          'items': [channel, channel],
        },
        {
          'items': [
            {...channel, 'type': 'private'},
          ],
        },
        {
          'items': [
            {...channel, 'id': '..'},
          ],
        },
        {
          'items': [
            {...channel, 'subscriber_count': -1},
          ],
        },
        {'items': [], 'next_cursor': 'more'},
      ];
      final api = makeApi((r) async => json(pages.removeAt(0)));
      await api.restoreSession();
      final chats = ChatApi(api);
      await expectLater(chats.searchChannels('xy'), fails);
      await expectLater(chats.searchChannels('x' * 65), fails);
      expect(pages, hasLength(5));
      for (var i = 0; i < 5; i++) {
        await expectLater(chats.searchChannels('valid'), fails);
      }
    },
  );

  Future<void> open(WidgetTester t, VibicApi api) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(VibicApp(api: api));
    await t.pumpAndSettle();
    // Let the platform permission check time out on the headless test runner.
    await t.pump(const Duration(seconds: 5));
    await t.tap(find.text('Вайбы'));
    await t.pumpAndSettle();
  }

  Future<void> query(WidgetTester t, String value) async {
    await t.enterText(find.byType(TextField), value);
    await t.pump(const Duration(milliseconds: 380));
    await t.pump();
  }

  testWidgets(
    'public search ignores old responses and permits viewing without subscription, read receipts or composer',
    (t) async {
      final late = Completer<http.Response>();
      final queries = <String>[];
      final requests = <String>[];
      final api = makeApi((r) async {
        requests.add('${r.method} ${r.url.path}');
        if (r.url.path == '/v2/channels/search') {
          final q = r.url.queryParameters['q']!;
          queries.add(q);
          if (q == 'пеш') return late.future;
          return json(result);
        }
        if (r.url.path == '/v2/chats/public')
          return json({
            ...channel,
            'my_role': null,
            'last_read_seq': 0,
            'last_event_seq': 2,
          });
        if (r.url.path == '/v2/chats/public/messages') {
          return json({
            'items': [
              {
                'id': 'post',
                'type': 'text',
                'content': 'Свежий пост',
                'seq': 1,
                'event_seq': 2,
                'is_mine': false,
                'created_at': '2026-12-01T12:34:00Z',
              },
            ],
            'has_more_before': false,
            'has_more_after': false,
          });
        }
        throw StateError('Unexpected request');
      });
      await open(t, api);
      await query(t, 'го');
      expect(queries, isEmpty);
      await query(t, 'пеш');
      await query(t, 'Горные');
      late.complete(json({'items': [], 'next_cursor': null}));
      await t.pumpAndSettle();
      expect(queries, ['пеш', 'Горные']);
      expect(find.text('@hiking'), findsOneWidget);
      await t.tap(find.text('Горные маршруты'));
      await t.pumpAndSettle();
      expect(find.text('Свежий пост'), findsOneWidget);
      expect(find.byType(RecordingGestureButton), findsNothing);
      expect(find.byType(TextField), findsNothing);
      await t.pump(const Duration(seconds: 3));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(requests, [
        'GET /v2/channels/search',
        'GET /v2/channels/search',
        'GET /v2/chats/public',
        'GET /v2/chats/public/messages',
      ]);
      await query(t, '');
      await t.pumpAndSettle();
      expect(find.text('Горные маршруты'), findsNothing);
    },
  );
  testWidgets('failed query retries and removed channel never opens', (
    t,
  ) async {
    var attempts = 0;
    final api = makeApi((r) async {
      if (r.url.path == '/v2/channels/search')
        return ++attempts == 1 ? json({}, 503) : json(result);
      expect(r.url.path, '/v2/chats/public');
      return json({}, 404);
    });
    await open(t, api);
    await query(t, '@hiking');
    await t.pumpAndSettle();
    expect(find.text('Вайбы не найдены'), findsNothing);
    await t.tap(find.text('Повторить'));
    await t.pumpAndSettle();
    await t.tap(find.text('Горные маршруты'));
    await t.pumpAndSettle();
    expect(find.text('Горные маршруты'), findsNothing);
    expect(find.text('Запрошенные данные не найдены.'), findsOneWidget);
    expect(attempts, 2);
  });
}
