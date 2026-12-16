import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/chat_recording.dart';
import 'package:vibic_flutter_preview/main.dart';
import 'package:vibic_flutter_preview/chat_realtime.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';
import 'package:vibic_flutter_preview/vibic_link.dart';

import 'community_fixture.dart';

const channel = {
  'id': 'public',
  'type': 'channel',
  'username': 'hiking',
  'name': 'Горные маршруты',
  'subscriber_count': 8,
  'avatar': null,
  'is_subscribed': false,
};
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

  test(
    'only canonical Vibic links parse and invite tokens never go to search',
    () async {
      final api = makeApi(
        (_) async => throw StateError('Unexpected outbound request'),
      );
      await api.restoreSession();
      final chats = ChatApi(api);
      final qr = const UsernameLink('Hiking').url;
      expect((VibicLink.parse(qr) as UsernameLink).username, 'hiking');
      for (final value in [
        'http://vibic.app/hiking',
        'https://vibic.app.fake/hiking',
        'https://fake@vibic.app/hiking',
        'https://vibic.app/../hiking',
        'https://vibic.app/hi%2Fking',
        'https://vibic.app/a?b',
        'https://vibic.app/join/abcd',
        'https://vibic.app/hiking#test',
        'https://vibic.app:8443/hiking',
      ]) {
        expect(VibicLink.parse(value), isNull);
        expect(await chats.searchChannels(value), isEmpty);
      }
      const url = 'https://vibic.app/join/Valid_Ab-19';
      expect((VibicLink.parse(url) as InvitationLink).token, 'Valid_Ab-19');
      expect(await chats.searchChannels(url), isEmpty);
      await expectLater(
        chats.resolveUsername(const UsernameLink('../hiking')),
        fails,
      );
    },
  );

  test(
    'shared namespace verifies exact owner and never creates a chat on lookup',
    () async {
      const user = {'id': 'person', 'first_name': 'Тест', 'username': 'hiking'};
      final responses = [
        {'type': 'user', 'user': user},
        {
          'type': 'user',
          'user': {...user, 'username': 'hiking2'},
        },
        {
          'type': 'channel',
          'channel': {...channel, 'my_role': null},
        },
        {
          'type': 'channel',
          'channel': {...channel, 'my_role': 'unknown'},
        },
      ];
      final api = makeApi((r) async {
        expect(r.method, 'GET');
        expect(r.url.path, '/v2/usernames/hiking');
        return json(responses.removeAt(0));
      });
      await api.restoreSession();
      final chats = ChatApi(api);
      const link = UsernameLink('hiking');
      expect((await chats.resolveUsername(link)).peerId, 'person');
      await expectLater(chats.resolveUsername(link), fails);
      expect((await chats.searchChannels(link.url)).single.isGuest, isTrue);
      await expectLater(chats.resolveUsername(link), fails);
    },
  );

  test('invitation preview cannot opt in to an admin role, stale decisions fail closed', () async {
    final link = VibicLink.parse('vibic.app/join/ABC-1234') as InvitationLink;
    const preview = {
      'role': 'admin',
      'expires_at': '2099-01-01T00:00:00Z',
      'is_member': false,
      'chat': channel,
    };
    final calls = <String>[];
    final api = makeApi((r) async {
      calls.add('${r.method} ${r.url.path}');
      if (r.method == 'GET') return json(preview);
      if (r.url.path.endsWith('/decline')) return http.Response('', 204);
      return json({
        ...channel,
        'my_role': calls.length == 2 ? 'subscriber' : 'admin',
      });
    });
    await api.restoreSession();
    final chats = ChatApi(api);
    final offer = await chats.previewInvite(link);
    expect(offer.isAdminOffer, isTrue);
    expect(calls, ['GET /v2/invites/ABC-1234']);
    await expectLater(chats.acceptInvite(offer), fails);
    expect((await chats.acceptInvite(offer)).canSend, isTrue);
    await chats.declineInviteCard(await chats.previewInvite(link));
    expect(calls.last, 'POST /v2/invites/ABC-1234/decline');
    await api.revokeRealtimeSession();
    await expectLater(chats.acceptInvite(offer), fails);
    expect(calls, hasLength(5));
  });

  test(
    'expired, mismatched or revoked invitations never yield a joinable preview',
    () async {
      final link = VibicLink.parse('vibic.app/join/ABC-1234') as InvitationLink;
      final responses = [
        json({
          'role': 'member',
          'chat': channel,
          'expires_at': '2099-01-01T00:00:00Z',
          'is_member': false,
        }),
        json({
          'role': 'admin',
          'chat': channel,
          'expires_at': '2001-01-01T00:00:00Z',
          'is_member': false,
        }),
        json({'code': 'invite_revoked'}, 410),
      ];
      final api = makeApi((r) async => responses.removeAt(0));
      await api.restoreSession();
      final chats = ChatApi(api);
      await expectLater(chats.previewInvite(link), fails);
      for (var i = 0; i < 2; i++) {
        await expectLater(
          chats.previewInvite(link),
          throwsA(isA<VibicProblem>().having((e) => e.status, 'gone', 410)),
        );
      }
    },
  );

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
    expect(find.text('Мои вайбы'), findsOneWidget);
    await t.tap(find.text('Общие вайбы'));
    await t.pumpAndSettle();
  }

  Future<void> query(WidgetTester t, String value) async {
    await t.enterText(find.byType(TextField), value);
    await t.pump(const Duration(milliseconds: 380));
    await t.pump();
  }

  testWidgets(
    'a channel returned in both server lists only appears once in My Vibes',
    (t) async {
      final api = makeApi(
        (r) async => json(result),
        chats: [
          {...channel, 'my_role': 'owner', 'is_subscribed': true},
          {'id': 'group', 'type': 'group', 'name': 'Группа'},
        ],
      );
      await open(t, api);
      expect(find.text('Горные маршруты'), findsNothing);
      await t.tap(find.text('Мои вайбы'));
      await t.pumpAndSettle();
      expect(find.text('Горные маршруты'), findsOneWidget);
      expect(find.text('Группа'), findsNothing);
      await t.tap(find.text('Чаты'));
      await t.pumpAndSettle();
      expect(find.text('Группа'), findsOneWidget);
      expect(find.text('Горные маршруты'), findsNothing);
      await t.tap(find.text('Сообщества'));
      await t.pumpAndSettle();
      expect(find.text('Группа'), findsOneWidget);
      expect(find.text('Горные маршруты'), findsNothing);
      await t.tap(find.byTooltip('Папки чатов'));
      await t.pumpAndSettle();
      await t.tap(find.text('Создать папку'));
      await t.pumpAndSettle();
      expect(find.text('Группа'), findsOneWidget);
      expect(find.text('Горные маршруты'), findsNothing);
    },
  );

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
  testWidgets(
    'pasting a channel QR link resolves its exact owner and rechecks access on tap',
    (t) async {
      final calls = <String>[];
      final api = makeApi((r) async {
        calls.add(r.url.path);
        const detail = {...channel, 'my_role': null};
        return switch (r.url.path) {
          '/v2/usernames/hiking' => json({
            'type': 'channel',
            'channel': detail,
          }),
          '/v2/chats/public' => json(detail),
          '/v2/chats/public/messages' => json({
            'items': [],
            'has_more_before': false,
            'has_more_after': false,
          }),
          _ => throw StateError('Unexpected request'),
        };
      });
      await open(t, api);
      await query(t, 'https://vibic.app/Hiking');
      await t.pumpAndSettle();
      expect(find.text('Горные маршруты'), findsOneWidget);
      await t.tap(find.text('Горные маршруты'));
      await t.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(calls, [
        '/v2/usernames/hiking',
        '/v2/chats/public',
        '/v2/chats/public/messages',
      ]);
    },
  );

  testWidgets(
    'a profile link that changed hands cannot open a private chat with either account',
    (t) async {
      var resolved = 0;
      final api = makeApi((r) async {
        expect(r.method, 'GET');
        expect(r.url.path, '/v2/usernames/hiking');
        return json({
          'type': 'user',
          'user': {
            'id': 'u${++resolved}',
            'username': 'hiking',
            'first_name': 'Света',
          },
        });
      });
      await t.pumpWidget(VibicApp(api: api));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 5));
      await t.tap(find.byTooltip('Новый чат'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'https://vibic.app/hiking');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      await t.tap(find.text('Света'));
      await t.pumpAndSettle();
      expect(resolved, 2);
      expect(find.text('Ссылка изменилась. Повторите поиск.'), findsOneWidget);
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
