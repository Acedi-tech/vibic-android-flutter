import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/outbox_session.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';
import 'package:vibic_flutter_preview/message_outbox.dart';
import 'package:vibic_flutter_preview/outbox_store.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory dir;
  late DateTime now;
  const first = PendingText('req-1', 'room-secret', 'private text Привет');
  const second = PendingText('req-2', 'room-secret', 'next');
  const ack = PreviewMessage(
    'accepted',
    '12:00',
    outgoing: true,
    serverId: 's',
    serverSeq: 1,
  );
  late List<int?> errors;
  late int accepted;
  Future<OutboxStore> open({String user = 'A', String host = 'api.invalid'}) =>
      OutboxStore.open(
        server: Uri.https(host, '/v2'),
        account: user,
        directory: dir.path,
        factory: databaseFactoryFfi,
      );
  MessageOutbox queue(
    OutboxStore db,
    Future<PreviewMessage> Function(PendingText) send, {
    Future<bool> Function(String)? canSend,
  }) => MessageOutbox(
    store: db,
    send: send,
    clock: () => now,
    canSend: canSend ?? (_) async => true,
    onDelivered: () => accepted++,
    onFailure: (e) => errors.add(e.status),
  );
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('vibic-queue-test-');
    now = DateTime.utc(2026, 12, 13);
    errors = [];
    accepted = 0;
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test(
    'real SQLite persists ciphertext only and isolates both server and user',
    () async {
      final db = await open();
      await db.add(first);
      await db.close();
      for (final file in dir.listSync().whereType<File>()) {
        final raw = latin1.decode(file.readAsBytesSync());
        expect(raw, isNot(contains(first.chatId)));
        expect(raw, isNot(contains('private text')));
      }
      for (final other in [
        await open(user: 'B'),
        await open(host: 'other.invalid'),
      ]) {
        expect(await other.pending(), isEmpty);
        await other.close(erase: true);
      }
      final restored = await open();
      expect((await restored.pending()).single.text, first.text);
      await restored.close(erase: true);
      expect(await const FlutterSecureStorage().readAll(), isEmpty);
      final next = await open();
      expect(await next.pending(), isEmpty);
      await next.close(erase: true);
    },
  );

  test('lost POST result is retried with exactly the same id and body after restart', () async {
    final seen = <String>[];
    Future<PreviewMessage> post(PendingText item) async {
      seen.add(jsonEncode([item.id, item.chatId, item.body]));
      if (seen.length == 1)
        throw const VibicProblem('lost', connectionFailed: true);
      return ack;
    }

    final before = queue(await open(), post);
    expect(await before.submit(first), isNull);
    await before.close(erase: false);
    final after = queue(await open(), post);
    await after.drain();
    expect(seen, hasLength(1));
    now = now.add(const Duration(seconds: 3));
    await Future.wait([after.drain(), after.drain()]);
    expect(seen, [seen.first, seen.first]);
    expect(accepted, 1);
    expect(await after.store.pending(), isEmpty);
    await after.close(erase: true);
  });

  test('Retry-After survives reconnect, same-chat FIFO does not block another chat', () async {
    final sent = <String>[];
    final q = queue(await open(), (item) async {
      sent.add(item.id);
      if (sent.length == 1)
        throw const VibicProblem('later', status: 429, retryAfter: 30);
      return ack;
    });
    await q.submit(first);
    await q.submit(second);
    await q.submit(const PendingText('third', 'other', 'ok'));
    now = now.add(const Duration(seconds: 29));
    await q.drain();
    expect(sent, ['req-1', 'third']);
    now = now.add(const Duration(seconds: 1));
    await q.drain();
    expect(sent, ['req-1', 'third', 'req-1', 'req-2']);
    await q.close(erase: true);
  });

  test('new payload cannot reuse an outstanding id, 409 never loops', () async {
    final q = queue(
      await open(),
      (_) async => throw const VibicProblem('conflict', status: 409),
    );
    await q.store.add(first);
    await expectLater(
      q.submit(PendingText(first.id, first.chatId, 'changed')),
      throwsA(isA<VibicProblem>().having((e) => e.status, 'status', 409)),
    );
    await q.drain();
    await q.drain();
    expect(errors, [409]);
    expect(await q.store.pending(), isEmpty);
    await q.close(erase: true);
  });

  test('loss of rights during recheck prevents the POST', () async {
    final started = Completer<void>();
    final allowed = Completer<bool>();
    var attempts = 0;
    final q = queue(
      await open(),
      (_) async {
        attempts++;
        return ack;
      },
      canSend: (_) async {
        started.complete();
        return allowed.future;
      },
    );
    await q.store.add(first);
    final run = q.drain();
    await started.future;
    final revoke = q.permission(first.chatId, false);
    allowed.complete(true);
    await Future.wait([run, revoke]);
    expect(attempts, 0);
    expect(await q.store.pending(), isEmpty);
    await q.close(erase: true);
  });

  test('cancel and logout never replay a waiting request', () async {
    final q = queue(
      await open(),
      (_) async => throw const VibicProblem('unavailable', status: 503),
    );
    await q.submit(first);
    await q.cancel(first.id);
    expect(await q.store.pending(), isEmpty);
    await q.submit(second);
    await q.close(erase: true);
    final db = await open();
    expect(await db.pending(), isEmpty);
    await db.close(erase: true);
  });

  test('real client persists failed POST, handles replay 200 and clears keys at logout', () async {
    final base = Uri.parse('https://api.invalid/v2');
    final posts = <String>[];
    var checks = 0;
    FlutterSecureStorage.setMockInitialValues({'vibic.refresh.$base': 'mock'});
    http.Response json(Object data, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(data)),
      status,
      headers: {'content-type': 'application/json'},
    );
    final api = VibicApi(
      baseUrl: base,
      socketConnector: null,
      client: MockClient((r) async {
        switch ('${r.method} ${r.url.path}') {
          case 'POST /v2/auth/refresh':
            return json({
              'access_token': 'access',
              'refresh_token': 'refresh',
              'access_expires_at': '2099-01-01T00:00:00Z',
            });
          case 'GET /v2/me':
            return json({'id': 'A'});
          case 'GET /v2/chats/room-secret':
            checks++;
            return json({'id': 'room-secret', 'type': 'group', 'name': 'demo'});
          case 'POST /v2/chats/room-secret/messages':
            posts.add(utf8.decode(r.bodyBytes));
            if (posts.length == 1) throw http.ClientException('lost response');
            return json({
              'id': 'm1',
              'chat_id': first.chatId,
              'seq': 1,
              'is_mine': true,
              'content': first.text,
              'type': 'text',
            });
          case 'POST /v2/auth/logout':
            return http.Response('', 204);
          default:
            fail('Unexpected action');
        }
      }),
    );
    final chat = ChatApi(api);
    Future<OutboxSession> attach() => OutboxSession.open(
      chat,
      onDelivered: () => accepted++,
      onFailure: (e) => errors.add(e.status),
      factory: databaseFactoryFfi,
      directory: dir.path,
      clock: () => now,
    );
    await expectLater(attach(), throwsA(isA<VibicProblem>()));
    await api.restoreSession();
    final initial = await attach();
    expect(await initial.queue.submit(first), isNull);
    await initial.close(erase: false);
    now = now.add(const Duration(seconds: 5));
    final resumed = await attach();
    await resumed.queue.drain();
    expect(checks, 1);
    expect(posts, hasLength(2));
    expect(posts.last, posts.first);
    expect(jsonDecode(posts.first), {
      'client_message_id': 'req-1',
      'type': 'text',
      'content': first.text,
    });
    expect(accepted, 1);
    await resumed.queue.store.add(second);
    await api.signOut();
    await resumed.close(erase: true);
    expect(api.activeSession, isNull);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
    expect(errors, isEmpty);
    final clean = await open();
    expect(await clean.pending(), isEmpty);
    await clean.close(erase: true);
  });

  test('modified ciphertext cannot be decrypted or transmitted', () async {
    final db = await open();
    await db.add(first);
    await db.close();
    final path = dir
        .listSync()
        .whereType<File>()
        .singleWhere((f) => f.path.endsWith('.db'))
        .path;
    final raw = await databaseFactoryFfi.openDatabase(path);
    final encrypted =
        (await raw.query('pending')).single['encrypted'] as List<int>;
    encrypted[encrypted.length - 1] ^= 1;
    await raw.update('pending', {'encrypted': encrypted});
    await raw.close();
    final restored = await open();
    var posts = 0;
    final q = queue(restored, (_) async {
      posts++;
      return ack;
    });
    await expectLater(q.drain(), throwsA(isA<VibicProblem>()));
    expect(posts, 0);
    await q.close(erase: true);
  });

  test(
    'cancel while authorizing preserves the next message in this chat',
    () async {
      final started = Completer<void>();
      final allow = Completer<bool>();
      final delivered = <String>[];
      final q = queue(
        await open(),
        (item) async {
          delivered.add(item.id);
          return ack;
        },
        canSend: (_) async {
          if (!started.isCompleted) started.complete();
          return allow.future;
        },
      );
      await q.store.add(first);
      await q.store.add(second);
      final pending = q.drain();
      await started.future;
      final canceled = q.cancel(first.id);
      allow.complete(true);
      await Future.wait([pending, canceled]);
      await q.drain();
      expect(delivered, [second.id]);
      expect(errors, isEmpty);
      await q.close(erase: true);
    },
  );
}
