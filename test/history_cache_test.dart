import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/chat_realtime.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';
import 'package:vibic_flutter_preview/history_cache.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  const keys = FlutterSecureStorage();
  final server = Uri.parse('https://chat.invalid/v2');
  const id = 'private-dialog-secret';
  const chat = PreviewChat(
    name: 'A',
    preview: '',
    time: '',
    serverId: id,
    lastEventSeq: 2,
  );
  late Directory dir;
  late HistoryCache cache;
  late int faults;
  HistoryWindow sample({int cursor = 2, int count = 2}) => HistoryWindow(
    [
      for (var i = 1; i <= count; i++)
        PreviewMessage(
          'private-message-$i',
          '13:25',
          outgoing: i % 2 == 0,
          serverId: 'message-$i',
          serverSeq: i,
          serverEventSeq: i,
          createdAt: DateTime(2026, 12, 13, 13, 25),
          mediaPath: 'private/path',
          type: MessageType.videoNote,
          mediaId: 'secret-media-$i',
          thumbnailId: 'secret-preview-$i',
          fullImage: 'https://signed.invalid/file',
          waveform: const [.1, .25],
        ),
    ],
    eventSeq: cursor,
    hasOlder: false,
    hasNewer: false,
  );
  Future<HistoryWindow?> read() =>
      cache.restore(id, minimumEvent: 2, cleared: 0);
  Future<void> seed() async {
    await cache.bind(server, 'one');
    await cache.confirm(chat);
    await cache.save(id, sample(), cleared: 0);
    expect((await read())?.messages, hasLength(2));
  }

  setUp(() {
    faults = 0;
    dir = Directory.systemTemp.createTempSync('vibic-history-');
    FlutterSecureStorage.setMockInitialValues({
      'vibic.refresh.$server': 'mock',
    });
    cache = HistoryCache(
      factory: databaseFactoryFfi,
      directory: dir.path,
      onError: () => faults++,
    );
  });
  tearDown(() async {
    await cache.close();
    await dir.delete(recursive: true);
  });

  test('cold open requires fresh membership, keeps encrypted DTOs and excludes paths', () async {
    await seed();
    await cache.close();
    for (final file in dir.listSync().whereType<File>()) {
      final contents = latin1.decode(file.readAsBytesSync());
      for (final text in [
        id,
        'private-message',
        'secret-media',
        'secret-preview',
        'private/path',
        'signed.invalid',
      ]) {
        expect(contents, isNot(contains(text)));
      }
    }
    await cache.bind(server, 'one');
    expect(await read(), isNull);
    await cache.confirm(chat);
    final restored = (await read())!.messages.last;
    expect(restored.content, 'private-message-2');
    expect(restored.outgoing, isTrue);
    expect(restored.mediaId, 'secret-media-2');
    expect(restored.thumbnailId, 'secret-preview-2');
    expect(restored.waveform, [.1, .25]);
    expect(restored.mediaPath, isNull);
    expect(restored.fullImage, isNull);
    expect(faults, 0);
  });

  test(
    'another server and a different account cannot restore a previous chat',
    () async {
      await seed();
      await cache.bind(Uri.parse('https://else.invalid/v2'), 'one');
      await cache.confirm(chat);
      expect(await read(), isNull);
      await cache.bind(server, 'two');
      await cache.confirm(chat);
      expect(await read(), isNull);
      await cache.bind(server, 'one');
      await cache.confirm(chat);
      expect(await read(), isNull);
    },
  );

  test('caps a continuous window, tolerates deleted numbers and rejects stale updates', () async {
    await seed();
    await cache.save(id, sample(cursor: 201, count: 201), cleared: 0);
    final window = (await read())!;
    expect(window.messages, hasLength(HistoryCache.maxMessages));
    expect(window.messages.first.serverSeq, 52);
    expect(window.hasOlder, isTrue);
    await cache.save(id, sample(), cleared: 0);
    expect((await read())!.eventSeq, 201);
    final messages = sample(cursor: 203, count: 3).messages..removeAt(1);
    await cache.save(
      id,
      HistoryWindow(messages, eventSeq: 203, hasOlder: false, hasNewer: false),
      cleared: 0,
    );
    expect((await read())!.messages.map((m) => m.serverSeq), [1, 3]);
    await cache.advance(id, event: 204);
    expect(await read(), isNull);
    await cache.save(id, sample(cursor: 203), cleared: 0);
    expect(await read(), isNull);
    expect(faults, 0);
  });

  test('clearing and revocation win over a late save', () async {
    await seed();
    await cache.advance(id, cleared: 1);
    await cache.save(id, sample(), cleared: 0);
    expect(await read(), isNull);
    final window = HistoryWindow(
      [sample().messages.last],
      eventSeq: 2,
      hasOlder: false,
      hasNewer: false,
    );
    await cache.save(id, window, cleared: 1);
    expect((await read())!.messages.single.serverSeq, 2);
    final write = cache.save(id, window, cleared: 1);
    await cache.revoke(id);
    await write;
    await cache.save(id, window, cleared: 1);
    expect(await read(), isNull);
    await cache.bind(server, 'one');
    await cache.confirm(chat);
    expect(await read(), isNull);
  });

  test('evicts only the oldest saved chat', () async {
    await seed();
    for (var i = 0; i < HistoryCache.maxChats; i++) {
      final name = 'room-$i';
      await cache.confirm(
        PreviewChat(name: '', preview: '', time: '', serverId: name),
      );
      await cache.save(name, sample(), cleared: 0);
    }
    expect(cache.savedIds, hasLength(HistoryCache.maxChats));
    expect(cache.savedIds, contains('room-0'));
    expect(await read(), isNull);
    expect(faults, 0);
  });

  test(
    'a damaged ciphertext fails closed without corrupting a second chat',
    () async {
      await seed();
      await cache.confirm(
        const PreviewChat(name: '', preview: '', time: '', serverId: 'other'),
      );
      await cache.save('other', sample(), cleared: 0);
      await cache.close();
      final file = dir.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.db'),
      );
      final db = await databaseFactoryFfi.openDatabase(file.path);
      await db.execute(
        'UPDATE windows SET body=zeroblob(length(body)) WHERE position=1',
      );
      await db.close();
      await cache.bind(server, 'one');
      await cache.confirm(chat);
      await cache.confirm(
        const PreviewChat(name: '', preview: '', time: '', serverId: 'other'),
      );
      expect(await read(), isNull);
      expect(cache.savedIds, {'other'});
      expect(
        (await cache.restore('other', minimumEvent: 2, cleared: 0))?.messages,
        hasLength(2),
      );
      expect(faults, 1);
    },
  );

  VibicApi client({
    int refresh = 200,
    Future<http.Response> Function()? check,
  }) => VibicApi(
    baseUrl: server,
    historyCache: cache,
    socketConnector: null,
    client: MockClient((request) async {
      switch (request.url.path) {
        case '/v2/auth/refresh':
          return http.Response(
            jsonEncode({
              'access_token': 'access',
              'refresh_token': 'refresh',
              'access_expires_at': '2099-01-01T00:00:00Z',
            }),
            refresh,
          );
        case '/v2/me':
          return http.Response('{"id":"one"}', 200);
        case '/v2/chats/$id':
          return check!();
        case '/v2/auth/logout':
          return http.Response('', 204);
        default:
          fail(request.url.path);
      }
    }),
  );
  test('cold start 401 removes the database and its protected key', () async {
    await seed();
    await cache.close();
    expect(await client(refresh: 401).restoreSession(), isNull);
    expect(await keys.readAll(), isEmpty);
    expect(dir.listSync(), isEmpty);
  });

  test('a missing chat is suspended on network error, restored on 200, purged on 404', () async {
    await seed();
    var status = 503;
    final api = client(
      check: () async => http.Response(
        '{"id":"$id","type":"group","last_event_seq":2}',
        status,
      ),
    );
    await api.restoreSession();
    final chats = ChatApi(api);
    await chats.reconcileCache([chat]);
    expect(await read(), isNotNull);
    await chats.reconcileCache([]);
    expect(await read(), isNull);
    expect(cache.savedIds, contains(id));
    status = 200;
    await chats.reconcileCache([]);
    expect(await read(), isNotNull);
    status = 404;
    await chats.reconcileCache([]);
    expect(cache.savedIds, isEmpty);
    await api.signOut();
    expect(await keys.readAll(), isEmpty);
  });

  test('a late 200 cannot regrant access after WS removal', () async {
    await seed();
    final delayed = Completer<http.Response>();
    final started = Completer<void>();
    final api = client(
      check: () {
        started.complete();
        return delayed.future;
      },
    );
    await api.restoreSession();
    final chats = ChatApi(api);
    final verify = chats.reconcileCache([]);
    await started.future;
    chats.observe(
      const RealtimeFrame('chat.removed', {
        'chat_id': id,
        'reason': 'removed_by_admin',
      }),
    );
    delayed.complete(http.Response('{"id":"$id","type":"group"}', 200));
    await verify;
    await cache.save(id, sample(), cleared: 0);
    expect(await read(), isNull);
    expect(cache.savedIds, isEmpty);
  });

  test(
    'sign-out erasure cannot be overtaken by a new login on the same account',
    () async {
      await seed();
      final erase = cache.erase(server);
      final fresh = cache.bind(server, 'one');
      await Future.wait([erase, fresh]);
      await cache.confirm(chat);
      expect(await read(), isNull);
      expect(faults, 0);
    },
  );
}
