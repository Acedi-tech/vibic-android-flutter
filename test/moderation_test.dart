import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/moderation.dart';
import 'package:vibic_flutter_preview/sanction.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

const me = '01234567-0000-4000-a000-000000000000';
const alice = '01234567-0000-4000-a000-000000000001';
const bob = '01234567-0000-4000-a000-000000000002';
const chat = '01234567-0000-4000-a000-000000000003';
const post = '01234567-0000-4000-a000-000000000004';
const other = '01234567-0000-4000-a000-000000000005';
const sanction = {
  'type': 'account_ban',
  'rule': '5.2',
  'until': null,
  'appeal_email': 'moderation@example.invalid',
};
const created = {
  'id': '01234567-0000-4000-a000-000000000006',
  'created_at': '2026-12-01T12:00:00Z',
};
const message = {
  'id': post,
  'type': 'text',
  'chat_id': chat,
  'sender': {'id': alice},
  'is_mine': false,
  'content': 'private',
};
http.Response json(Object value, [int status = 200]) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json'},
);
Future<VibicApi> session(MockClientHandler handler) async {
  final uri = Uri.parse('https://reports.invalid/v2');
  FlutterSecureStorage.setMockInitialValues({'vibic.refresh.$uri': 'old'});
  final api = VibicApi(
    baseUrl: uri,
    client: MockClient((r) async {
      if (r.url.path == '/v2/auth/refresh')
        return json({
          'access_token': 'a',
          'refresh_token': 'r',
          'access_expires_at': '2099-01-01T00:00:00Z',
        });
      if (r.url.path == '/v2/me') return json({'id': me});
      return handler(r);
    }),
  );
  await api.restoreSession();
  return api;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fails = throwsA(isA<VibicProblem>());
  test('double tap, lost response and manual retry share a single frozen selection', () async {
    final bodies = <String>[];
    final api = await session((r) async {
      expect(r.method, 'POST');
      expect(r.url.path, '/v2/reports');
      bodies.add(r.body);
      if (bodies.length == 1) throw http.ClientException('offline');
      return json(created);
    });
    final selected = <VibicJson>[
      {...message},
    ];
    final report = ReportSubmission.messages(
      api,
      ReportReason.spam,
      chatId: chat,
      chatType: 'group',
      role: 'member',
      messages: selected,
    );
    selected.clear();
    await Future.wait([
      expectLater(report.submit(), fails),
      expectLater(report.submit(), fails),
    ]);
    expect(bodies, hasLength(1));
    await report.submit();
    await report.submit();
    expect(bodies, [bodies.first, bodies.first]);
    final body = jsonDecode(bodies.first);
    expect(body, {
      'client_report_id': isA<String>(),
      'subject': 'messages',
      'reason': 'spam',
      'chat_id': chat,
      'message_ids': [post],
    });
    await ReportSubmission.user(api, ReportReason.fraud, alice).submit();
    expect(
      jsonDecode(bodies.last)['client_report_id'],
      isNot(body['client_report_id']),
    );
  });
  test('own, mixed, duplicated, excessive and cross-chat selections rejected locally', () async {
    final api = await session(
      (r) async => throw StateError('no HTTP expected'),
    );
    expect(() => ReportSubmission.user(api, ReportReason.spam, me), fails);
    expect(
      () =>
          ReportSubmission.channel(api, ReportReason.spam, chat, role: 'admin'),
      fails,
    );
    for (final rows in <List<VibicJson>>[
      [],
      [message, message],
      [
        message,
        {
          ...message,
          'id': other,
          'sender': {'id': bob},
        },
      ],
      [
        {
          ...message,
          'sender': {'id': me},
        },
      ],
      [
        {...message, 'chat_id': other},
      ],
      [
        {...message, 'is_mine': true},
      ],
      [
        {...message, 'deleted': true},
      ],
      List.filled(11, message),
    ]) {
      expect(
        () => ReportSubmission.messages(
          api,
          ReportReason.spam,
          chatId: chat,
          chatType: 'private',
          role: 'member',
          messages: rows,
        ),
        fails,
      );
    }
  });
  test(
    'anonymous posts require no author and cannot be reported by channel staff',
    () async {
      final api = await session((r) async {
        expect(jsonDecode(r.body)['message_ids'], [post, other]);
        expect(r.body, isNot(contains('sender')));
        return json(created, 201);
      });
      ReportSubmission selection(String? role) => ReportSubmission.messages(
        api,
        ReportReason.other,
        chatId: chat,
        chatType: 'channel',
        role: role,
        messages: [
          {...message, 'sender': null},
          {...message, 'sender': null, 'id': other},
        ],
      );
      expect(() => selection('owner'), fails);
      expect(() => selection('admin'), fails);
      await selection(null).submit();
    },
  );
  test(
    'no automatic report retry on conflict, limit or after session loss',
    () async {
      var calls = 0;
      final api = await session((r) async {
        calls++;
        return calls == 1
            ? json({'code': 'idempotency_conflict'}, 409)
            : json({}, 429);
      });
      final submission = ReportSubmission.channel(
        api,
        ReportReason.violence,
        chat,
        role: 'subscriber',
      );
      await expectLater(submission.submit(), fails);
      expect(calls, 1);
      await expectLater(submission.submit(), fails);
      expect(calls, 2);
      await api.revokeRealtimeSession();
      await expectLater(submission.submit(), fails);
      expect(calls, 2);
    },
  );
  test('service, deleted and suspended channels do not allow replies even for the owner', () async {
    final responses = [
      {
        'type': 'private',
        'block': 'none',
        'peer': {'id': alice, 'is_service': true},
      },
      {
        'type': 'private',
        'block': 'none',
        'peer': {'id': alice, 'deleted': true},
      },
      {
        'type': 'channel',
        'my_role': 'owner',
        'sanction': {...sanction, 'type': 'channel_takedown'},
      },
      {
        'type': 'private',
        'block': 'none',
        'peer': {'id': alice, 'deleted': false, 'is_service': false},
      },
    ];
    final chats = ChatApi(
      await session((r) async => json({'id': chat, ...responses.removeAt(0)})),
    );
    expect((await chats.getChat(chat)).canSend, isFalse);
    expect((await chats.getChat(chat)).canSend, isFalse);
    final takenDown = await chats.getChat(chat);
    expect(takenDown.canSend, isFalse);
    expect(takenDown.restriction, contains('Вайб снят'));
    expect((await chats.getChat(chat)).canSend, isTrue);
  });
  test('403 includes rule, duration and appeal contact only when supplied by server', () async {
    final api = await session(
      (r) async => json({'code': 'sanctioned', 'sanction': sanction}, 403),
    );
    await expectLater(
      api.authorized('GET', '/chats/$chat'),
      throwsA(
        isA<VibicProblem>().having(
          (e) => e.message,
          'reason',
          allOf(
            contains('5.2'),
            contains('бессрочно'),
            contains('moderation@example.invalid'),
          ),
        ),
      ),
    );
    expect(
      Sanction.parse({...sanction, 'until': '2027-01-01T00:00:00Z'})?.message,
      contains('по местному времени'),
    );
    expect(Sanction.parse({...sanction, 'until': 'bad'}), isNull);
    expect(Sanction.parse({...sanction, 'appeal_email': 'bad'}), isNull);
    expect(Sanction.parse({...sanction}..remove('until')), isNull);
  });
}
