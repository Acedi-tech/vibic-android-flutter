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
              return _json({'id': 'avatar', 'kind': 'avatar', 'file_size': 3, 'blocked': false});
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
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(
          platform == TargetPlatform.android ? 320 : 390,
          720,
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
        first.complete();
        await tester.pumpAndSettle();
        expect(find.text('Нет подключения'), findsOneWidget);
        status = 503;
        await tester.tap(find.text('Повторить'));
        await tester.pumpAndSettle();
        expect(find.text('Не удалось загрузить чаты'), findsOneWidget);
        status = 200;
        await tester.tap(find.text('Повторить'));
        await tester.pumpAndSettle();
        expect(find.text('Чатов пока нет'), findsOneWidget);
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
