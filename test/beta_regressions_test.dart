// Beta regressions. All HTTP and secure storage calls are mocked.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/chat_list_state.dart';
import 'package:vibic_flutter_preview/chat_realtime.dart';
import 'package:vibic_flutter_preview/chats.dart';
import 'package:vibic_flutter_preview/conversation.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';
import 'package:vibic_flutter_preview/new_chat.dart';
import 'package:vibic_flutter_preview/theme.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

final _base = Uri.parse('https://beta.invalid/v2');
final _key = 'vibic.refresh.$_base';
const _storage = FlutterSecureStorage();

VibicJson _tokens(String label) => {
  'access_token': 'mock-access-$label',
  'refresh_token': 'mock-refresh-$label',
  'access_expires_at': '2099-01-01T00:00:00Z',
};

http.Response _json(Object value) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  200,
  headers: {'content-type': 'application/json'},
);

Future<VibicApi> _session(MockClientHandler handler) async {
  FlutterSecureStorage.setMockInitialValues({_key: 'mock-initial'});
  final api = VibicApi(
    baseUrl: _base,
    socketConnector: null,
    client: MockClient((request) async {
      switch ('${request.method} ${request.url.path}') {
        case 'POST /v2/auth/refresh':
          return _json(_tokens('current'));
        case 'GET /v2/me':
          return _json({'id': 'mock-user'});
        default:
          return handler(request);
      }
    }),
  );
  await api.restoreSession();
  expect(await _storage.read(key: _key), 'mock-refresh-current');
  return api;
}

class _Events extends ChatRealtime {
  _Events(super.api);
  final controller = StreamController<RealtimeNotice>.broadcast();

  @override
  Stream<RealtimeNotice> get events => controller.stream;
}

class _Channel extends ChatApi {
  _Channel(super.api);
  @override
  late final _Events realtime = _Events(api);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'V06 invalid cursors and mixed room frames never remove or replace history',
    () async {
      VibicJson removed(int event) => {
        'message_id': 'm',
        'event_seq': event,
        'deleted': true,
        'message': null,
      };
      final pages = [
        [removed(3), removed(2)],
        [removed(2), removed(2)],
        [removed(1)],
        <VibicJson>[],
        [
          {...removed(3), 'message_id': '..'},
        ],
        [
          {
            'message_id': 'm',
            'event_seq': 3,
            'deleted': false,
            'message': {'chat_id': 'room', 'id': 'm', 'seq': 0, 'event_seq': 3},
          },
        ],
      ];
      final chats = ChatApi(
        await _session(
          (r) async => _json({'items': pages.removeAt(0), 'has_more': true}),
        ),
      );
      while (pages.isNotEmpty) {
        await expectLater(
          chats.changes('room', since: 1, readByOthers: 0),
          throwsA(isA<VibicProblem>()),
        );
      }
      for (final frame in [
        RealtimeFrame('message.deleted', {
          'chat_id': 'room',
          'message_id': 'm',
          'event_seq': -1,
        }),
        RealtimeFrame('message.new', {
          'chat_id': 'room',
          'message': {
            'id': 'm',
            'chat_id': 'elsewhere',
            'seq': 1,
            'event_seq': 3,
          },
        }),
      ]) {
        expect(chats.messageChange(frame, readByOthers: 0), isNull);
      }
    },
  );

  test(
    'D4 invitation, system and mixed blocked albums never offer forwarding',
    () async {
      final api = await _session(
        (r) async => _json({
          'items': [
            {'id': 'a', 'type': 'invite', 'seq': 1},
            {'id': 'b', 'type': 'system', 'seq': 2},
            {
              'id': 'c',
              'type': 'album',
              'seq': 3,
              'attachments': [
                {'id': 'photo', 'kind': 'image', 'blocked': false},
                {'id': 'hidden', 'kind': 'image', 'blocked': true},
              ],
            },
            {
              'id': 'd',
              'type': 'voice',
              'seq': 4,
              'attachments': [
                {'id': 'clip', 'kind': 'voice', 'blocked': false},
              ],
            },
            {'id': 'e', 'type': 'text', 'seq': 5, 'content': 'ordinary'},
          ],
          'has_more_before': false,
        }),
      );
      final page = await ChatApi(api).history('room');
      expect(page.messages.map((m) => m.canForward), [
        false,
        false,
        false,
        true,
        true,
      ]);
      expect(page.messages[2].mediaId, 'photo');
    },
  );

  group('D2 and D3 recheck rights against the current message', () {
    const original = PreviewMessage(
      'before',
      '09:00',
      serverId: 'm',
      serverSeq: 3,
      serverEventSeq: 4,
    );
    const source = {
      'id': 'm',
      'chat_id': 'room',
      'seq': 3,
      'event_seq': 4,
      'content': 'before',
      'type': 'text',
      'is_mine': false,
      'forwarded_from': null,
    };
    for (final scenario in [
      'edit',
      'delete',
      'downgraded',
      'otherGroupAuthor',
      'forwarded',
      'stale',
      'wrongChat',
      'caption',
      'empty',
      'missing204',
    ]) {
      test(scenario, () async {
        final mutations = <String>[];
        final row = <String, dynamic>{
          ...source,
          if (scenario == 'stale') 'event_seq': 5,
          if (scenario == 'wrongChat') 'chat_id': 'other',
          if (scenario == 'forwarded') 'forwarded_from': {'type': 'user'},
          if (scenario == 'caption') 'type': 'album',
          if (scenario == 'downgraded') 'is_mine': true,
        };
        final chats = ChatApi(
          await _session((r) async {
            if (r.url.path == '/v2/chats/room/messages') {
              expect(r.url.queryParameters, {'around_seq': '3', 'limit': '2'});
              return _json({
                'items': [row],
              });
            }
            if (r.url.path == '/v2/chats/room')
              return _json({
                'id': 'room',
                'name': 'Room',
                'type': {'otherGroupAuthor', 'delete'}.contains(scenario)
                    ? 'group'
                    : 'channel',
                'my_role': scenario == 'downgraded' ? 'subscriber' : 'admin',
              });
            expect(r.url.path, '/v2/messages/m');
            mutations.add(r.method);
            if (r.method == 'DELETE')
              return scenario == 'missing204'
                  ? _json({})
                  : http.Response('', 204);
            final edited = scenario == 'caption' ? null : 'after';
            expect(jsonDecode(r.body), {'content': edited});
            return _json({...row, 'content': edited, 'event_seq': 5});
          }),
        );
        if (scenario == 'delete') {
          await chats.deleteForEveryone('room', original);
          expect(mutations, ['DELETE']);
        } else if (scenario == 'missing204') {
          await expectLater(
            chats.deleteForEveryone('room', original),
            throwsA(isA<VibicProblem>()),
          );
          expect(mutations, ['DELETE']);
        } else {
          final result = chats.editContent(
            'room',
            original,
            {'caption', 'empty'}.contains(scenario) ? null : 'after',
          );
          if (scenario == 'edit' || scenario == 'caption') {
            expect((await result).serverEventSeq, 5);
            expect(mutations, ['PATCH']);
          } else {
            await expectLater(result, throwsA(isA<VibicProblem>()));
            expect(mutations, isEmpty);
          }
        }
      });
    }
  });

  void mockPhonePermission() {
    const channel = MethodChannel('flutter_contacts');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => 'notDetermined',
    );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
  }

  group('People and conversations', () {
    const person = {'id': 'friend', 'first_name': 'Борис', 'username': 'boris'};
    const private = {
      'id': 'chat',
      'type': 'private',
      'peer': person,
      'block': 'none',
    };
    const created = {'id': 'group', 'type': 'group', 'name': 'Команда'};
    final fails = throwsA(isA<VibicProblem>());

    test(
      'username lookup rejects unrelated, duplicate and malformed people',
      () async {
        final good = {
          'items': [person],
          'next_cursor': null,
        };
        Object reply = good;
        final chats = ChatApi(
          await _session((r) async {
            expect(r.url.path, '/v2/users/search');
            expect(r.url.queryParameters, {'username': 'Bor'});
            return _json(reply);
          }),
        );
        expect((await chats.search(' @Bor ')).single.peerId, 'friend');
        for (final bad in [
          {},
          {'items': [], 'next_cursor': 'extra'},
          {
            'items': [null],
          },
          {
            'items': [person, person],
          },
          {
            'items': List.generate(21, (i) => {...person, 'id': 'user-$i'}),
          },
          for (final change in <VibicJson>[
            {'id': '../me'},
            {'first_name': false},
            {'is_service': true},
            {'deleted': true},
            {'username': 'alice'},
            {
              'avatar': {'id': 5},
            },
            {'presence': 'invalid'},
          ])
            {
              'items': [
                {...person, ...change},
              ],
            },
        ]) {
          reply = bad;
          await expectLater(chats.search('@Bor'), fails);
        }
      },
    );

    test('phone lookup keeps the number out of URLs and validates the recipient before opening', () async {
      var calls = 0;
      Object reply = person;
      final chats = ChatApi(
        await _session((r) async {
          expect(r.method, 'POST');
          expect(r.url.hasQuery, isFalse);
          calls++;
          if (r.url.path == '/v2/users/lookup') {
            expect(jsonDecode(r.body), {'phone': '+79991234567'});
            return _json(reply);
          }
          expect(r.url.path, '/v2/chats/private');
          expect(jsonDecode(r.body), {'user_id': 'friend'});
          return _json(private);
        }),
      );
      await expectLater(chats.openByPhone('abc'), fails);
      await expectLater(chats.openPrivate('../me'), fails);
      expect(calls, 0);
      expect((await chats.openByPhone('8 (999) 123-45-67')).serverId, 'chat');
      reply = {...person, 'id': null};
      await expectLater(chats.openByPhone('+79991234567'), fails);
      expect(calls, 3);
    });

    test('private chat must match the selected person and explicitly allow replies', () async {
      Object reply = private;
      final chats = ChatApi(await _session((_) async => _json(reply)));
      expect((await chats.openPrivate('friend')).canSend, isTrue);
      for (final value in ['by_me', 'by_peer', 'unknown', null]) {
        reply = {...private, 'block': value};
        expect((await chats.openPrivate('friend')).canSend, isFalse);
      }
      reply = {
        ...private,
        'peer': {...person, 'is_blocked_by_me': true},
      };
      expect((await chats.openPrivate('friend')).canSend, isFalse);
      for (final bad in [
        {
          ...private,
          'peer': {'id': 'other'},
        },
        {...private, 'type': 'group'},
        {...private, 'id': 'x/y'},
        {...private, 'peer': 4},
      ]) {
        reply = bad;
        await expectLater(chats.openPrivate('friend'), fails);
      }
    });

    test('group creation distinguishes skipped invitations from an incomplete receipt', () async {
      const sent = {'user_id': 'a', 'result': 'sent', 'reason': null};
      const skipped = {
        'user_id': 'b',
        'result': 'skipped',
        'reason': 'blocked',
      };
      Object? invites = [skipped, sent];
      var calls = 0;
      final chats = ChatApi(
        await _session((r) async {
          calls++;
          expect(r.url.path, '/v2/chats/group');
          expect(jsonDecode(utf8.decode(r.bodyBytes)), {
            'name': 'Команда',
            'invite_user_ids': ['a', 'b'],
          });
          return _json({'chat': created, 'invites': invites});
        }),
      );
      create() => chats.createGroup(
        name: ' Команда ',
        description: ' ',
        invitees: ['a', 'b'],
      );
      expect((await create()).skipped, 1);
      final incomplete = [
        null,
        [sent],
        [sent, sent],
        [sent, false],
        [
          sent,
          {...skipped, 'user_id': 'stranger'},
        ],
        [
          sent,
          {...skipped, 'result': 'pending'},
        ],
        [
          sent,
          {...skipped, 'reason': 'new_reason'},
        ],
      ];
      for (final bad in incomplete) {
        invites = bad;
        final result = await create();
        expect(result.chat.serverId, 'group');
        expect(result.skipped, isNull);
      }
      expect(calls, 1 + incomplete.length);
    });

    test('invalid create requests are rejected before POST and returned chat type and owner are checked', () async {
      var calls = 0;
      const channel = {
        'id': 'channel',
        'name': 'Test',
        'username': 'test_1',
        'type': 'channel',
        'my_role': 'owner',
      };
      Object reply = channel;
      final chats = ChatApi(
        await _session((r) async {
          calls++;
          if (r.url.path == '/v2/chats/channel') {
            expect(jsonDecode(r.body), {'name': 'Test', 'username': 'test_1'});
          }
          return _json(reply);
        }),
      );
      for (final ids in [
        ['a', 'a'],
        ['..'],
        ['mock-user'],
        List.generate(51, (i) => 'id-$i'),
      ]) {
        await expectLater(
          chats.createGroup(name: 'Test', description: '', invitees: ids),
          fails,
        );
      }
      create({
        String name = ' Test ',
        String username = 'Test_1',
        String description = '',
      }) => chats.createChannel(
        name: name,
        username: username,
        description: description,
      );
      await expectLater(create(username: '123ab'), fails);
      await expectLater(create(name: ' '), fails);
      await expectLater(create(name: 'a' * 129), fails);
      await expectLater(create(description: 'Я' * 256), fails);
      expect(calls, 0);
      expect((await create()).canSend, isTrue);
      for (final bad in [
        created,
        {...channel, 'my_role': 'subscriber'},
        {...channel, 'username': 'other'},
      ]) {
        reply = bad;
        await expectLater(create(), fails);
      }
      reply = {'chat': channel, 'invites': []};
      await expectLater(
        chats.createGroup(name: 'Test', description: '', invitees: []),
        fails,
      );
      reply = {'chat': created, 'invites': []};
      expect(
        (await chats.createGroup(
          name: 'Test',
          description: '',
          invitees: [],
        )).skipped,
        0,
      );
    });
  });

  testWidgets(
    'D5 keeps the draft and retries the exact request after unrelated acknowledgments',
    (tester) async {
      final requests = <String>[];
      final delivered = <PreviewMessage>[];
      final api = ChatApi(
        await _session((r) async {
          if (r.method != 'POST')
            return _json({
              'items': [],
              'has_more_before': false,
              'has_more_after': false,
            });
          requests.add(utf8.decode(r.bodyBytes));
          final body = jsonDecode(requests.last);
          final receipt = {
            'id': 'm',
            'seq': 1,
            'chat_id': 'chat',
            'type': 'text',
            'content': body['content'],
            'is_mine': true,
          };
          return _json(switch (requests.length) {
            1 => {...receipt, 'is_mine': false},
            2 => {...receipt, 'content': 'Другое сообщение'},
            3 => {...receipt, 'type': 'system'},
            4 => {
              ...receipt,
              'attachments': [
                {'id': 'other', 'kind': 'image'},
              ],
            },
            _ => receipt,
          });
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: vibicTheme(
            brightness: Brightness.light,
            palette: const VibicPalette.light(),
          ),
          home: ConversationScreen(
            chat: const PreviewChat(
              name: 'Анна',
              preview: '',
              time: '',
              serverId: 'chat',
              peerId: 'a',
            ),
            api: api,
            sent: const [],
            onSend: delivered.add,
            onForward: (_) {},
            pinnedIndices: [],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      await tester.enterText(field, 'До встречи 👋');
      await tester.pump();
      for (var attempt = 0; attempt < 5; attempt++) {
        expect(
          tester.widget<TextField>(field).controller!.text,
          'До встречи 👋',
        );
        expect(delivered, isEmpty);
        await tester.tap(find.byTooltip('Отправить'));
        await tester.pumpAndSettle();
      }
      expect(requests, hasLength(5));
      expect(requests.toSet(), hasLength(1));
      expect(delivered.single.content, 'До встречи 👋');
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    },
  );

  testWidgets(
    'blocked send hides the composer until new rights arrive and preserves the draft',
    (tester) async {
      var sends = 0;
      final api = _Channel(
        await _session((r) async {
          expect(r.url.path, '/v2/chats/chat/messages');
          if (r.method == 'POST') {
            sends++;
            return http.Response('{"code":"blocked_by_peer"}', 403);
          }
          return _json({
            'items': [],
            'has_more_before': false,
            'has_more_after': false,
          });
        }),
      );
      addTearDown(() async {
        await api.realtime.controller.close();
        api.realtime.dispose();
      });
      PreviewChat person({bool allowed = true, String id = 'peer'}) =>
          PreviewChat(
            name: 'Борис',
            preview: '',
            time: '',
            serverId: 'chat',
            peerId: id,
            canSend: allowed,
          );
      await tester.pumpWidget(
        MaterialApp(
          theme: vibicTheme(
            brightness: Brightness.dark,
            palette: const VibicPalette.dark(),
          ),
          home: ConversationScreen(
            chat: person(),
            api: api,
            sent: const [],
            onSend: (_) => fail('Denied'),
            onForward: (_) {},
            pinnedIndices: [],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      await tester.enterText(field, 'Черновик');
      await tester.pump();
      await tester.tap(find.byTooltip('Отправить'));
      await tester.pumpAndSettle();
      expect(sends, 1);
      expect(field, findsNothing);
      for (final next in [
        person(allowed: false),
        person(id: 'other'),
        person(),
      ]) {
        api.realtime.controller.add(RefreshedChats([next]));
        await tester.pumpAndSettle();
        expect(
          field,
          next.canSend && next.peerId == 'peer' ? findsOneWidget : findsNothing,
        );
      }
      expect(find.text('Черновик'), findsOneWidget);
      expect(sends, 1);
    },
  );

  testWidgets(
    'forwarding rechecks a stale destination and excludes blocked chats',
    (tester) async {
      VibicJson contact(String id, String block) => {
        'id': id,
        'type': 'private',
        'block': block,
        'peer': {'id': 'user-$id', 'first_name': id},
      };
      mockPhonePermission();
      var checks = 0;
      var sends = 0;
      final api = await _session((r) async {
        if (r.method == 'POST') sends++;
        switch (r.url.path) {
          case '/v2/chats':
            return _json({
              'items': r.url.queryParameters.containsKey('type')
                  ? []
                  : [
                      contact('Alice', 'none'),
                      contact('Boris', 'none'),
                      contact('Chris', 'by_me'),
                    ],
            });
          case '/v2/chats/Alice/messages':
            return _json({
              'items': [
                {
                  'id': 'incoming',
                  'seq': 1,
                  'type': 'text',
                  'content': 'Пересылаемый текст',
                  'is_mine': false,
                  'created_at': '2026-10-03T10:01:00Z',
                },
              ],
              'has_more_before': false,
            });
          case '/v2/chats/Boris':
            checks++;
            return _json(contact('Boris', 'by_peer'));
          default:
            throw StateError(r.url.path);
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: vibicTheme(
            brightness: Brightness.dark,
            palette: const VibicPalette.dark(),
          ),
          home: ChatsScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chris'), findsOneWidget);
      await tester.tap(find.text('Alice'));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Пересылаемый текст'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Переслать'));
      await tester.pumpAndSettle();
      expect(find.text('Chris'), findsNothing);
      await tester.tap(find.text('Boris'));
      await tester.pumpAndSettle();
      expect(checks, 1);
      expect(sends, 0);
      expect(
        find.text('Отправка сообщений в этот чат недоступна.'),
        findsOneWidget,
      );
      expect(find.text('Повторить'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('V02 open channel follows role changes for this chat only', (
    tester,
  ) async {
    final api = _Channel(
      await _session((request) async {
        expect(request.url.path, '/v2/chats/channel/messages');
        return _json({
          'items': [],
          'has_more_after': false,
          'has_more_before': false,
        });
      }),
    );
    addTearDown(() async {
      await api.realtime.controller.close();
      api.realtime.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: vibicTheme(
          brightness: Brightness.dark,
          palette: const VibicPalette.dark(),
        ),
        home: ConversationScreen(
          chat: const PreviewChat(
            name: 'Test',
            preview: '',
            time: '',
            isChannel: true,
            type: ChatType.community,
            serverId: 'channel',
          ),
          api: api,
          sent: const [],
          onSend: (_) {},
          onForward: (_) {},
          pinnedIndices: [],
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> update(String id, String role) async {
      api.realtime.controller.add(
        RealtimeFrame('chat.updated', {'chat_id': id, 'my_role': role}),
      );
      await tester.pumpAndSettle();
    }

    expect(find.byType(TextField), findsOneWidget);
    await update('other', 'subscriber');
    expect(find.byType(TextField), findsOneWidget);
    await update('channel', 'subscriber');
    expect(find.byType(TextField), findsNothing);
    await update('channel', 'admin');
    expect(find.byType(TextField), findsOneWidget);
    for (final allowed in [false, true]) {
      api.realtime.controller.add(
        RefreshedChats([
          PreviewChat(
            name: 'Test',
            time: '',
            preview: '',
            serverId: 'channel',
            type: ChatType.community,
            isChannel: true,
            canSend: allowed,
          ),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), allowed ? findsOneWidget : findsNothing);
    }
  });

  for (final outcome in ['success', 'persistent', 'other', 'expired']) {
    test('V05 bounded avatar upload, $outcome', () async {
      final bytes = Uint8List.fromList([3, 2, 1]);
      var starts = 0;
      var puts = 0;
      var completes = 0;
      final api = await _session((request) async {
        switch (request.url.path) {
          case '/v2/media/uploads':
            starts++;
            return _json({
              'media_id': 'avatar',
              'upload': {
                'method': 'PUT',
                'headers': {'Content-Length': '3'},
                'url': 'https://storage.invalid/image',
                'expires_at': outcome == 'expired'
                    ? '2000-01-01T00:00:00Z'
                    : '2099-01-01T00:00:00Z',
              },
            });
          case '/image':
            expect(request.url.host, 'storage.invalid');
            expect(request.method, 'PUT');
            expect(request.headers['authorization'], isNull);
            expect(request.bodyBytes, bytes);
            puts++;
            return http.Response('', 200);
          case '/v2/media/avatar/complete':
            completes++;
            if (outcome == 'success' && completes == 2)
              return _json({
                'id': 'avatar',
                'kind': 'avatar',
                'file_size': 3,
                'blocked': false,
              });
            return http.Response(
              jsonEncode({
                'code': outcome == 'other' ? 'conflict' : 'upload_incomplete',
              }),
              409,
            );
          default:
            throw StateError('Unexpected upload operation');
        }
      });
      if (outcome == 'success') {
        expect(await api.uploadAvatar(bytes), 'avatar');
      } else {
        await expectLater(
          api.uploadAvatar(bytes),
          throwsA(isA<VibicProblem>()),
        );
      }
      expect(starts, 1);
      expect(
        puts,
        outcome == 'expired'
            ? 0
            : outcome == 'other'
            ? 1
            : 2,
      );
      expect(completes, puts);
    });
  }

  testWidgets(
    'V03 unread badges preserve exact accessibility counts at the cap',
    (tester) async {
      mockPhonePermission();
      final api = await _session((request) async {
        expect(request.url.path, '/v2/chats');
        return _json({
          'items': [
            for (final n in [0, 1, 99, 100])
              {
                'id': 'chat-$n',
                'name': 'room $n',
                'type': 'group',
                'unread_count': n,
              },
          ],
        });
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: vibicTheme(
            brightness: Brightness.dark,
            palette: const VibicPalette.dark(),
          ),
          home: ChatsScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();
      for (final text in ['1', '99', '99+']) {
        expect(find.text(text), findsOneWidget);
      }
      expect(find.text('0'), findsNothing);
      expect(find.text('100'), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp('Непрочитанных: 100')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp('Непрочитанных: 0')), findsNothing);
    },
  );

  test(
    'V06 reject inconsistent history before acknowledging any item',
    () async {
      final first = {'id': 'a', 'chat_id': 'chat', 'seq': 4, 'content': 'A'};
      var second = <String, dynamic>{};
      final api = ChatApi(
        await _session(
          (request) async => _json({
            'items': [first, second],
          }),
        ),
      );
      for (final override in [
        {'seq': 3},
        {'id': 'a'},
        {'chat_id': 'other'},
        {'seq': null},
      ]) {
        second = {...first, 'seq': 6, 'id': 'b', ...override};
        await expectLater(api.history('chat'), throwsA(isA<VibicProblem>()));
      }
      second = {...first, 'seq': 6, 'id': 'b'};
      expect((await api.history('chat')).messages.length, 2);
      await expectLater(
        api.history('chat', after: 4),
        throwsA(isA<VibicProblem>()),
      );
      await expectLater(
        api.history('chat', before: 6),
        throwsA(isA<VibicProblem>()),
      );
      await expectLater(
        api.history('chat', after: 4, around: 5),
        throwsArgumentError,
      );
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      '461:6 $platform loading, offline, retry, server error, empty and compose',
      (tester) async {
        mockPhonePermission();
        if (platform == TargetPlatform.iOS) {
          // The default test font wraps the three filters onto a second line.
          final inter = FontLoader('Inter')
            ..addFont(rootBundle.load('assets/Inter.ttf'));
          await tester.runAsync(inter.load);
        }
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(
          platform == TargetPlatform.android ? 320 : 390,
          platform == TargetPlatform.android ? 720 : 844,
        );
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        var status = 0;
        final first = Completer<void>();
        final api = await _session((request) async {
          expect(request.url.path, '/v2/chats');
          await first.future;
          if (status == 0) throw http.ClientException('offline');
          if (status == 503) return http.Response('{}', status);
          return _json({'items': [], 'next_cursor': null});
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: vibicTheme(
              brightness: Brightness.dark,
              palette: const VibicPalette.dark(),
            ).copyWith(platform: platform),
            home: ChatsScreen(api: api),
          ),
        );
        expect(find.byType(ChatListSkeleton), findsOneWidget);
        void checkNoticePosition(ChatNotice kind) {
          if (platform != TargetPlatform.iOS) return;
          final title = tester.getTopLeft(find.text(kind.title));
          final action = tester.getBottomRight(find.byType(FilledButton));
          expect((title.dy + action.dy) / 2, closeTo(409.5, 1));
        }

        first.complete();
        await tester.pumpAndSettle();
        expect(find.text('Нет подключения'), findsOneWidget);
        checkNoticePosition(ChatNotice.offline);
        status = 503;
        await tester.tap(find.text('Повторить'));
        await tester.pumpAndSettle();
        expect(find.text('Не удалось загрузить чаты'), findsOneWidget);
        checkNoticePosition(ChatNotice.error);
        status = 200;
        await tester.tap(find.text('Повторить'));
        await tester.pumpAndSettle();
        expect(find.text('Чатов пока нет'), findsOneWidget);
        checkNoticePosition(ChatNotice.empty);
        await tester.tap(find.text('Начать чат'));
        await tester.pumpAndSettle();
        expect(find.byType(NewChatScreen), findsOneWidget);
      },
    );
  }

  for (final deleted in [true, false]) {
    test('V01 missing message with deleted=$deleted', () async {
      final api = await _session((request) async {
        expect(request.url.path, '/v2/chats/sample/changes');
        return _json({
          'items': [
            {
              'message_id': 'm',
              'event_seq': 2,
              'deleted': deleted,
              'message': null,
            },
          ],
          'has_more': false,
        });
      });
      final result = ChatApi(api).changes('sample', since: 1, readByOthers: 0);
      if (deleted) {
        final event = (await result).items.single;
        expect(event.id, 'm');
        expect(event.message, isNull);
      } else {
        // Reject the damaged page before a deletion or cursor advance.
        await expectLater(result, throwsA(isA<VibicProblem>()));
      }
    });
  }

  test(
    'V04 delayed profile response cannot repopulate revoked storage',
    () async {
      final started = Completer<void>();
      final reply = Completer<http.Response>();
      final api = await _session((request) async {
        expect(request.method, 'PATCH');
        expect(request.url.path, '/v2/me');
        started.complete();
        return reply.future;
      });
      final save = api.updateProfile({'first_name': 'Test'});
      await started.future.timeout(const Duration(seconds: 3));
      await api.revokeRealtimeSession();
      expect(await _storage.read(key: _key), isNull);
      reply.complete(_json({'tokens': _tokens('late')}));
      try {
        await save;
      } on VibicProblem catch (error) {
        expect(error.status, 401);
      }
      expect(await _storage.containsKey(key: _key), isFalse);
      expect(api.sessionExpired.value, isTrue);
    },
  );

  test('V06 invalid chat list is reported as a controlled error', () async {
    final api = await _session((request) async {
      expect(request.url.path, '/v2/chats');
      return _json({'items': 'invalid'});
    });
    await expectLater(ChatApi(api).list(), throwsA(isA<VibicProblem>()));
  });
}
