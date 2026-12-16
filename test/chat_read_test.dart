import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/history_cache.dart';
import 'package:vibic_flutter_preview/chat_read_cursor.dart';
import 'package:vibic_flutter_preview/chat_realtime.dart';
import 'package:vibic_flutter_preview/conversation.dart';
import 'package:vibic_flutter_preview/theme.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class _History extends HistoryCache {
  int lookups = 0;
  @override
  Future<void> bind(Uri server, String account) async {}
  @override
  Future<HistoryWindow?> restore(
    String id, {
    required int minimumEvent,
    required int cleared,
  }) async {
    lookups++;
    if (minimumEvent != 2 || id != 'c') return null;
    return const HistoryWindow(
      [
        PreviewMessage(
          'cached text',
          '12:02',
          serverId: 'm2',
          serverSeq: 2,
          serverEventSeq: 2,
        ),
      ],
      eventSeq: 2,
      hasOlder: false,
      hasNewer: false,
    );
  }
}

class _Events extends ChatRealtime {
  _Events(super.api);
  final frames = StreamController<RealtimeNotice>.broadcast();
  @override
  Stream<RealtimeNotice> get events => frames.stream;
}

class _Chat extends ChatApi {
  _Chat(super.api);
  @override
  late final _Events realtime = _Events(api);

  void emit(String type, VibicJson data) {
    realtime.frames.add(RealtimeFrame(type, {'chat_id': 'c', ...data}));
  }
}

VibicJson _message(int i, {bool mine = false}) => {
  'id': 'm$i',
  'chat_id': 'c',
  'event_seq': i,
  'seq': i,
  'content': 'message $i',
  'type': 'text',
  'is_mine': mine,
};

class _Scenario {
  final requests = <Map<String, String>>[];
  final reads = <int>[];
  late _Chat chat;
  int accessStatus = 200;
  int accessChecks = 0;
  final nav = GlobalKey<NavigatorState>();
  Future<void> open(
    WidgetTester tester, {
    required List<VibicJson> items,
    int lastRead = 0,
    int unread = 0,
    bool channel = false,
    bool privatePreview = false,
    bool more = false,
    bool older = false,
    List<VibicJson> later = const [],
    List<VibicJson> earlier = const [],
    int? lastEvent,
    HistoryCache? local,
    int? historyError,
    Future<http.Response> Function(http.Request)? postMessage,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 610);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final base = Uri.parse('https://beta.invalid/v2');
    FlutterSecureStorage.setMockInitialValues({'vibic.refresh.$base': 'mock'});
    http.Response json(Object value) => http.Response(
      jsonEncode(value),
      200,
      headers: {'content-type': 'application/json'},
    );
    final api = VibicApi(
      baseUrl: base,
      historyCache: local,
      socketConnector: null,
      client: MockClient((request) async {
        switch ('${request.method} ${request.url.path}') {
          case 'POST /v2/auth/refresh':
            return json({
              'access_token': 'mock',
              'refresh_token': 'mock',
              'access_expires_at': '2099-01-01T00:00:00Z',
            });
          case 'GET /v2/me':
            return json({'id': 'me'});
          case 'GET /v2/chats':
            return json({
              'items': [
                {
                  'id': 'c',
                  'name': 'Test',
                  'type': privatePreview
                      ? 'private'
                      : channel
                      ? 'channel'
                      : 'group',
                  if (privatePreview)
                    'peer': {'id': 'peer', 'first_name': 'Анна'},
                  'last_read_seq': lastRead,
                  'unread_count': unread,
                  'last_event_seq': lastEvent ?? items.last['event_seq'],
                },
              ],
            });
          case 'GET /v2/chats/c':
            accessChecks++;
            if (accessStatus != 200) return http.Response('{}', accessStatus);
            return json({'id': 'c', 'type': 'group', 'name': 'Test'});
          case 'GET /v2/chats/c/messages':
            final query = request.url.queryParameters;
            requests.add(query);
            if (historyError == 0) throw http.ClientException('offline');
            if (historyError != null) return http.Response('{}', historyError);
            if (query['around_seq'] != null &&
                earlier.any(
                  (m) => m['seq'].toString() == query['around_seq'],
                )) {
              return json({
                'items': [...earlier, ...items],
              });
            }
            if (query.containsKey('after_seq')) return json({'items': later});
            if (query.containsKey('before_seq'))
              return json({'items': earlier});
            return json({
              'items': items,
              'has_more_after': more,
              'has_more_before': older,
            });
          case 'GET /v2/chats/c/changes':
            return json({'items': [], 'has_more': false});
          case 'POST /v2/chats/c/messages' when postMessage != null:
            return postMessage(request);
          case 'POST /v2/chats/c/read':
            final body = jsonDecode(request.body) as Map;
            expectSync(body.keys, ['seq']);
            reads.add(body['seq'] as int);
            return http.Response('', 204);
          default:
            fail('Unexpected request ${request.url.path}');
        }
      }),
    );
    await api.restoreSession();
    chat = _Chat(api);
    addTearDown(() async {
      await chat.realtime.frames.close();
      chat.realtime.dispose();
    });
    final model = (await chat.list()).single;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: vibicTheme(
          brightness: Brightness.dark,
          palette: const VibicPalette.dark(),
        ),
        home: const SizedBox.shrink(),
      ),
    );
    unawaited(
      nav.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) => ConversationScreen(
            api: chat,
            previewHeader: privatePreview,
            chat: model,
            sent: const [],
            onSend: (_) {},
            onForward: (_) {},
            pinnedIndices: [],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    nav.currentState!.pop();
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('out-of-order frames do not acknowledge the missing message', (
    t,
  ) async {
    final s = _Scenario();
    await s.open(t, items: [_message(1), _message(2)], lastRead: 2);
    s.chat.emit('message.new', {'message': _message(4)});
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 2));
    expect(find.text('message 4'), findsOneWidget);
    expect(s.reads, isEmpty);
    s.chat.emit('message.new', {'message': _message(3)});
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 2));
    expect(find.text('message 3'), findsOneWidget);
    expect(find.text('message 4'), findsOneWidget);
    expect(s.reads, [4]);
    await s.finish(t);
  });

  testWidgets(
    'glass sits over history but leaves the first unread row visible',
    (t) async {
      final s = _Scenario();
      await s.open(
        t,
        items: [for (var i = 1; i <= 40; i++) _message(i)],
        lastRead: 19,
        unread: 21,
        privatePreview: true,
      );
      final headerBottom = t.getBottomLeft(find.byTooltip('Меню чата')).dy;
      expect(t.getTopLeft(find.byType(CustomScrollView)).dy, 0);
      expect(
        t.getTopLeft(find.text('message 20')).dy,
        greaterThanOrEqualTo(headerBottom),
      );
      expect(find.text('message 20').hitTestable(), findsOneWidget);
      expect(s.reads.single, inInclusiveRange(20, 29));
      await t.drag(find.byType(CustomScrollView), const Offset(0, 1800));
      await t.pumpAndSettle();
      expect(
        t.getTopLeft(find.text('message 1')).dy,
        greaterThanOrEqualTo(headerBottom),
      );
      expect(find.text('message 1').hitTestable(), findsOneWidget);
      await s.finish(t);
    },
  );

  for (final echo in [true, false]) {
    testWidgets(
      'lost send reply retries a single message with WebSocket echo=$echo',
      (t) async {
        final scenario = _Scenario();
        final posts = <VibicJson>[];
        final ack = {..._message(2, mine: true), 'content': 'Проверка сети'};
        await scenario.open(
          t,
          items: [_message(1)],
          lastRead: 1,
          postMessage: (request) async {
            posts.add(jsonDecode(utf8.decode(request.bodyBytes)) as VibicJson);
            if (posts.length == 1)
              throw http.ClientException('connection lost');
            return http.Response.bytes(
              utf8.encode(jsonEncode(ack)),
              200,
              headers: {'content-type': 'application/json'},
            );
          },
        );
        final input = find.byType(TextField);
        if (echo) {
          addTearDown(t.view.resetViewInsets);
          t.view.viewInsets = const FakeViewPadding(bottom: 260);
        }
        await t.enterText(input, 'Проверка сети');
        await t.pump();
        await t.tap(find.byTooltip('Отправить'));
        await t.pumpAndSettle();
        expect(posts, hasLength(1));
        expect(posts.single['client_message_id'], isNotEmpty);
        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.byTooltip('Отправить').hitTestable(), findsOneWidget);
        expect(t.widget<TextField>(input).controller!.text, 'Проверка сети');
        if (echo) {
          scenario.chat.emit('message.new', {'message': ack});
          await t.pumpAndSettle();
        }
        await t.tap(find.byTooltip('Отправить'));
        await t.pumpAndSettle();
        expect(posts, hasLength(2));
        expect(posts.last, posts.first);
        expect(t.widget<TextField>(input).controller!.text, isEmpty);
        scenario.chat.emit('message.new', {'message': ack});
        await t.pumpAndSettle();
        expect(find.text('Проверка сети'), findsOneWidget);
        await scenario.finish(t);
      },
    );
  }

  testWidgets(
    'search loads earlier pages without acknowledging and reveals the selected message',
    (t) async {
      final scenario = _Scenario();
      await scenario.open(
        t,
        items: [_message(3), _message(4)],
        lastRead: 4,
        older: true,
        earlier: [_message(1), _message(2)],
      );
      await t.tap(find.byTooltip('Меню чата'));
      await t.pumpAndSettle();
      await t.tap(find.text('Поиск в переписке'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '  MESSAGE 1 ');
      await t.pump();
      await t.pump(const Duration(milliseconds: 370));
      await t.pumpAndSettle();
      expect(scenario.requests.last, {'before_seq': '3'});
      expect(scenario.reads, isEmpty);
      await t.tap(find.text('message 1'));
      await t.pumpAndSettle();
      expect(scenario.requests.last, {'around_seq': '1'});
      expect(find.text('message 1').hitTestable(), findsOneWidget);
      expect(scenario.reads, isEmpty);
      await scenario.finish(t);
    },
  );
  testWidgets(
    'acknowledgements coalesce, obey the remote cursor and flush on exit',
    (tester) async {
      final posts = <int>[];
      final cursor = ChatReadCursor(2, (seq) async => posts.add(seq));
      cursor.show(2);
      cursor.show(3);
      await tester.pump();
      cursor.show(4);
      cursor.show(5);
      await tester.pump(const Duration(milliseconds: 999));
      expect(posts, [3]);
      await tester.pump(const Duration(milliseconds: 1));
      expect(posts, [3, 5]);
      cursor.confirm(8);
      cursor.show(7);
      cursor.show(9);
      cursor.close(flush: true);
      await tester.pump();
      expect(posts, [3, 5, 9]);
      cursor.show(10);
      await tester.pump(const Duration(seconds: 2));
      expect(posts, [3, 5, 9]);
    },
  );

  testWidgets(
    'a failed read waits for retry and never rolls back another device',
    (tester) async {
      final posts = <int>[];
      final delayed = Completer<void>();
      final cursor = ChatReadCursor(0, (seq) async {
        posts.add(seq);
        if (posts.length == 1) throw const VibicProblem('offline');
        await delayed.future;
      });
      cursor.show(5);
      await tester.pump(const Duration(seconds: 4));
      expect(cursor.confirmed, 0);
      expect(posts, [5]);
      cursor.retry();
      cursor.confirm(9);
      delayed.complete();
      await tester.pump();
      cursor.close(flush: true);
      expect(posts, [5, 5]);
      expect(cursor.confirmed, 9);
    },
  );

  testWidgets(
    'only painted rows around first unread are read, then both edges page',
    (tester) async {
      final s = _Scenario();
      await s.open(
        tester,
        items: [for (var i = 11; i <= 40; i++) _message(i)],
        lastRead: 20,
        unread: 30,
        more: true,
        older: true,
        earlier: [for (var i = 1; i <= 10; i++) _message(i)],
        later: [for (var i = 41; i <= 50; i++) _message(i)],
        lastEvent: 50,
      );
      expect(s.requests, [
        {'around_seq': '21'},
      ]);
      expect(find.text('message 21').hitTestable(), findsOneWidget);
      expect(s.reads.single, inInclusiveRange(21, 29));
      final first = s.reads.single;
      s.chat.emit('message.new', {'message': _message(51)});
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 1100));
      await tester.pumpAndSettle();
      expect(s.requests.last, {'before_seq': '11'});
      expect(s.reads, [first]);
      for (var i = 0; i < 8 && s.requests.length < 3; i++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -650));
        await tester.pumpAndSettle();
      }
      expect(s.requests.last, {'after_seq': '40'});
      for (
        var i = 0;
        i < 5 && find.text('message 51').hitTestable().evaluate().isEmpty;
        i++
      ) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
        await tester.pumpAndSettle();
      }
      expect(find.text('message 51').hitTestable(), findsOneWidget);
      await s.finish(tester);
      expect(s.reads.last, 51);
    },
  );

  testWidgets('a covered chat and a background app do not read new messages', (
    tester,
  ) async {
    final s = _Scenario();
    await s.open(tester, items: [_message(1)], lastRead: 1);
    expect(s.requests.single, isEmpty);
    unawaited(
      s.nav.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const SizedBox.shrink()),
      ),
    );
    await tester.pumpAndSettle();
    s.chat.emit('message.new', {'message': _message(2)});
    await tester.pumpAndSettle();
    expect(s.reads, isEmpty);
    s.nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(s.reads, [2]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    s.chat.emit('message.new', {'message': _message(3)});
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(s.reads, [2]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(s.reads, [2, 3]);
    await s.finish(tester);
  });
  testWidgets('read events advance outgoing checks only for this chat', (
    tester,
  ) async {
    final s = _Scenario();
    await s.open(
      tester,
      items: [_message(1), _message(2, mine: true)],
      lastRead: 2,
    );
    expect(find.bySemanticsLabel(RegExp('Отправлено')), findsOneWidget);
    s.chat.emit('read', {'chat_id': 'other', 'user_id': 'user', 'seq': 5});
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('Прочитано')), findsNothing);
    s.chat.emit('read', {'user_id': 'me', 'seq': 2});
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('Прочитано')), findsNothing);
    s.chat.emit('read', {'user_id': 'user', 'seq': 2});
    s.chat.emit('read', {'user_id': 'user', 'seq': 1});
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('Прочитано')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Отправлено')), findsNothing);
    expect(s.reads, isEmpty);
    await s.finish(tester);
  });
  testWidgets('channel has no checks and honors another device reading ahead', (
    tester,
  ) async {
    final s = _Scenario();
    await s.open(
      tester,
      channel: true,
      items: [_message(1, mine: true)],
      lastRead: 1,
    );
    s.chat.emit('read', {'user_id': 'user', 'seq': 1});
    s.chat.emit('chat.updated', {'last_read_seq': 2});
    s.chat.emit('message.new', {'message': _message(2)});
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('Прочитано')), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Отправлено')), findsNothing);
    await s.finish(tester);
    expect(s.reads, isEmpty);
  });

  testWidgets('list refresh restores missed checks and clears old history', (
    tester,
  ) async {
    final s = _Scenario();
    await s.open(
      tester,
      items: [_message(1), _message(2, mine: true)],
      lastRead: 2,
    );
    s.chat.realtime.frames.add(
      const RefreshedChats([
        PreviewChat(
          name: 'Test',
          time: '',
          preview: '',
          serverId: 'c',
          clearedSeq: 1,
          readByOthers: 2,
          lastReadSeq: 2,
        ),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text('message 1'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Прочитано')), findsOneWidget);
    expect(s.accessChecks, 0);
    await s.finish(tester);
  });
  testWidgets('a missing list item needs a confirmed 404 before closing', (
    tester,
  ) async {
    final s = _Scenario();
    await s.open(tester, items: [_message(1)], lastRead: 1);
    for (final status in [503, 200, 404]) {
      s.accessStatus = status;
      s.chat.realtime.frames.add(const RefreshedChats([]));
      await tester.pumpAndSettle();
      expect(
        find.text('message 1'),
        status == 404 ? findsNothing : findsOneWidget,
      );
    }
    expect(s.accessChecks, 3);
    expect(s.nav.currentState!.canPop(), isFalse);
  });
  testWidgets(
    'removal cancels a queued acknowledgement and closes only this group',
    (tester) async {
      final s = _Scenario();
      await s.open(tester, items: [_message(1)]);
      s.chat.emit('chat.removed', {
        'chat_id': 'other',
        'reason': 'removed_by_admin',
      });
      s.chat.emit('message.new', {'message': _message(2)});
      await tester.pumpAndSettle();
      expect(find.text('message 2'), findsOneWidget);
      s.chat.emit('chat.removed', {'reason': 'removed_by_admin'});
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(s.reads, [1]);
      expect(s.nav.currentState!.canPop(), isFalse);
    },
  );

  testWidgets(
    'a short unread page fills only the viewport and tolerates deleted seqs',
    (tester) async {
      final s = _Scenario();
      await s.open(
        tester,
        items: [_message(1), _message(5)],
        lastRead: 2,
        unread: 40,
        more: true,
        later: [for (var i = 6; i <= 45; i++) _message(i)],
      );
      expect(s.requests, [
        {'around_seq': '3'},
        {'after_seq': '5'},
      ]);
      expect(find.text('message 5').hitTestable(), findsOneWidget);
      await s.finish(tester);
      expect(s.reads.last, inInclusiveRange(6, 13));
    },
  );

  testWidgets(
    'a pending POST is serialized, and a denied session never retries',
    (tester) async {
      final response = Completer<void>();
      final posts = <int>[];
      final cursor = ChatReadCursor(3, (seq) async {
        posts.add(seq);
        await response.future;
      });
      cursor.show(4);
      cursor.show(6);
      await tester.pump(const Duration(seconds: 2));
      expect(posts, [4]);
      response.completeError(const VibicProblem('denied', status: 403));
      await tester.pump();
      cursor.retry();
      cursor.show(7);
      cursor.close(flush: true);
      await tester.pump(const Duration(seconds: 2));
      expect(posts, [4]);
      expect(cursor.confirmed, 3);
    },
  );

  testWidgets(
    'invalid realtime data cannot replace a valid message with the same event',
    (tester) async {
      final s = _Scenario();
      await s.open(tester, items: [_message(1)], lastRead: 1);
      s.chat.emit('message.new', {
        'message': {..._message(2), 'content': 12},
      });
      await tester.pumpAndSettle();
      expect(s.reads, isEmpty);
      s.chat.emit('message.new', {'message': _message(2)});
      await tester.pumpAndSettle();
      expect(find.text('message 2'), findsOneWidget);
      await s.finish(tester);
      expect(s.reads, [2]);
    },
  );

  for (final status in [0, 503, 403, 404, 422]) {
    testWidgets(
      'initial history fallback respects server access, status $status',
      (tester) async {
        final s = _Scenario();
        final cache = _History();
        await s.open(
          tester,
          items: [_message(2)],
          lastRead: 2,
          local: cache,
          historyError: status,
        );
        final fallback = status == 0 || status == 503;
        expect(cache.lookups, fallback ? 1 : 0);
        expect(
          find.text('cached text'),
          fallback ? findsOneWidget : findsNothing,
        );
        expect(s.reads, isEmpty);
        await s.finish(tester);
      },
    );
  }
}
