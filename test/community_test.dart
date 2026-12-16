import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/chat_realtime.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

import 'community_fixture.dart';

const room = '/v2/chats/room';
const link = {
  'id': 'link',
  'token': 'TestLink123',
  'url': 'https://vibic.app/join/TestLink123',
  'created_by': {'id': 'me'},
  'created_at': '2026-12-16T08:00:00Z',
  'expires_at': '2099-01-01T00:00:00Z',
  'max_uses': 10,
  'uses': 0,
};
Map<String, Object> participant(String id, String role) => {
  'user': {'id': id, 'first_name': id},
  'role': role,
  'joined_at': '2026-12-15T11:00:00Z',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fails = throwsA(isA<VibicProblem>());
  late ChatApi chats;
  late Community group;
  late List<String> log;
  Future<void> open({
    String type = 'group',
    String role = 'owner',
    bool flag = false,
    Future<http.Response> Function(http.Request)? serve,
  }) async {
    log = [];
    final api = makeApi((r) async {
      if (r.method == 'GET' && r.url.path == room)
        return json({
          'id': 'room',
          'type': type,
          'my_role': role,
          'members_can_invite': flag,
        });
      log.add('${r.method} ${r.url.path}');
      if (serve == null) fail('unexpected request');
      return serve(r);
    });
    await api.restoreSession();
    chats = ChatApi(api);
    group = await chats.community('room');
  }

  void demote() => chats.observe(
    const RealtimeFrame('chat.updated', {
      'chat_id': 'room',
      'my_role': 'member',
    }),
  );
  test(
    'owner creates, lists across pages and revokes a bounded link by ID only',
    () async {
      await open(
        serve: (r) async {
          if (r.method == 'POST') {
            expect(jsonDecode(r.body), {'expires_in': '7d', 'max_uses': 10});
            return json(link, 201);
          }
          if (r.method == 'DELETE') return http.Response('', 204);
          if (r.url.queryParameters['cursor'] == null)
            return json({
              'items': [link],
              'next_cursor': 'next/1',
            });
          expect(r.url.queryParameters['cursor'], 'next/1');
          return json({
            'items': [
              {
                ...link,
                'id': 'expired',
                'expires_at': '2026-12-17T08:00:00Z',
                'created_at': '2026-12-16T08:00:00Z',
                'uses': 10,
              },
              {
                ...link,
                'id': 'old',
                'created_at': '2020-01-01T00:00:00Z',
                'expires_at': '2020-01-02T00:00:00Z',
              },
            ],
            'next_cursor': null,
          });
        },
      );
      final created = await group.createLink(InviteLifetime.week, maxUses: 10);
      expect(created.url, link['url']);
      expect((await group.links()).single.id, 'link');
      await group.revoke(created);
      await group.revoke(created);
      expect(log, [
        'POST $room/invites',
        'GET $room/invites',
        'GET $room/invites',
        'DELETE $room/invites/link',
        'DELETE $room/invites/link',
      ]);
    },
  );
  test('rejects foreign domains, mismatched tokens, creator and unsupported limits', () async {
    var body = <String, Object?>{};
    await open(serve: (r) async => json({...link, ...body}, 201));
    for (final bad in [
      {'url': 'https://else.invalid/join/TestLink123'},
      {'token': 'different'},
      {'id': '../other'},
      {
        'created_by': {'id': 'other'},
      },
      {'max_uses': null},
    ]) {
      body = bad;
      await expectLater(
        group.createLink(InviteLifetime.hour, maxUses: 10),
        fails,
      );
    }
    await expectLater(group.createLink(InviteLifetime.hour, maxUses: 2), fails);
    expect(log, hasLength(5));
  });
  test('unlimited admin links include explicit null and cannot be revoked across scopes', () async {
    await open(
      role: 'admin',
      serve: (r) async {
        expect(jsonDecode(r.body), {'expires_in': '1d', 'max_uses': null});
        return json({...link, 'max_uses': null}, 201);
      },
    );
    final created = await group.createLink(InviteLifetime.day, maxUses: null);
    final second = await chats.community('room');
    await expectLater(second.revoke(created), fails);
    demote();
    await expectLater(group.revoke(created), fails);
    expect(log, hasLength(1));
  });
  test(
    'member cards require the flag and preserve individual skip reasons',
    () async {
      await open(role: 'member');
      await expectLater(group.inviteMembers(['a']), fails);
      await open(
        role: 'member',
        flag: true,
        serve: (r) async {
          expect(jsonDecode(r.body), {
            'user_ids': ['a', 'b', 'c', 'd', 'e'],
          });
          return json({
            'items': [
              {'user_id': 'a', 'result': 'sent', 'reason': null},
              for (final (id, why) in [
                ('b', 'blocked'),
                ('c', 'no_private_chat'),
                ('d', 'already_invited'),
                ('e', 'already_member'),
              ])
                {'user_id': id, 'result': 'skipped', 'reason': why},
            ],
          });
        },
      );
      await expectLater(group.links(), fails);
      await expectLater(group.offerAdmin(['a']), fails);
      for (final users in [
        <String>[],
        ['a', 'a'],
        ['me'],
        ['bad/id'],
        List.generate(51, (i) => 'u$i'),
      ]) {
        await expectLater(group.inviteMembers(users), fails);
      }
      expect(await group.inviteMembers(['a', 'b', 'c', 'd', 'e']), {
        'a': CardResult.sent,
        'b': CardResult.blocked,
        'c': CardResult.noPrivateChat,
        'd': CardResult.alreadyInvited,
        'e': CardResult.alreadyMember,
      });
      expect(log, ['POST $room/invite-cards']);
    },
  );
  test('duplicate, ambiguous or repeated invite submissions never trigger a batch retry', () async {
    final response = Completer<http.Response>();
    await open(serve: (r) => response.future);
    final pending = group.inviteMembers(['a', 'b']);
    await expectLater(group.inviteMembers(['a', 'b']), fails);
    response.complete(
      json({
        'items': [
          {'user_id': 'a', 'result': 'sent', 'reason': null},
        ],
      }),
    );
    await expectLater(pending, fails);
    expect(log, hasLength(1));
  });
  test('owner can change group roles, remove and transfer even with an early socket echo', () async {
    await open(
      serve: (r) async {
        switch (r.method) {
          case 'GET':
            return json({
              'items': [
                participant('me', 'owner'),
                participant('a', 'member'),
                participant('b', 'admin'),
              ],
              'next_cursor': null,
            });
          case 'DELETE':
            return http.Response('', 204);
          case 'PATCH':
            expect(r.url.path, '$room/participants/a');
            expect(jsonDecode(r.body), {'role': 'admin'});
            return json(participant('a', 'admin'));
          case 'POST':
            expect(r.url.path, '$room/transfer-owner');
            expect(jsonDecode(r.body), {'user_id': 'a'});
            chats.observe(
              const RealtimeFrame('chat.updated', {
                'chat_id': 'room',
                'my_role': 'admin',
              }),
            );
            return json({'id': 'room', 'type': 'group', 'my_role': 'admin'});
          default:
            fail('unexpected request');
        }
      },
    );
    final users = await group.participants();
    await expectLater(group.remove(users.first), fails);
    await expectLater(group.transferOwnership(users.first), fails);
    final promoted = await group.setAdmin(users[1], enabled: true);
    expect(promoted.role, CommunityRole.admin);
    await group.remove(users[2]);
    await group.transferOwnership(promoted);
    await expectLater(group.participants(), fails);
    expect(log, [
      'GET $room/participants',
      'PATCH $room/participants/a',
      'DELETE $room/participants/b',
      'POST $room/transfer-owner',
    ]);
  });
  test('admin can remove only ordinary group members', () async {
    await open(
      role: 'admin',
      serve: (r) async => r.method == 'GET'
          ? json({
              'items': [
                participant('o', 'owner'),
                participant('a', 'admin'),
                participant('m', 'member'),
              ],
              'next_cursor': null,
            })
          : http.Response('', 204),
    );
    final users = await group.participants();
    expect(users.map(group.canRemove), [false, false, true]);
    await expectLater(group.remove(users[1]), fails);
    await expectLater(group.setAdmin(users.last, enabled: true), fails);
    await expectLater(group.transferOwnership(users.last), fails);
    await group.remove(users.last);
    expect(log.last, 'DELETE $room/participants/m');
  });
  test('channel admins are offered by card only, subscribers cannot be removed or made owners', () async {
    await open(
      type: 'channel',
      serve: (r) async {
        if (r.method == 'GET')
          return json({
            'items': [
              participant('s', 'subscriber'),
              participant('a', 'admin'),
            ],
            'next_cursor': null,
          });
        if (r.method == 'PATCH') {
          expect(jsonDecode(r.body), {'role': 'subscriber'});
          return json(participant('a', 'subscriber'));
        }
        expect(r.url.path, '$room/invite-cards');
        return json({
          'items': [
            {'user_id': 's', 'result': 'sent', 'reason': null},
          ],
        });
      },
    );
    final users = await group.participants();
    expect(users.map(group.canTransfer), [false, true]);
    await expectLater(
      group.createLink(InviteLifetime.day, maxUses: null),
      fails,
    );
    await expectLater(group.remove(users.first), fails);
    await expectLater(group.setAdmin(users.first, enabled: true), fails);
    await expectLater(group.transferOwnership(users.first), fails);
    await expectLater(group.inviteMembers(['s']), fails);
    expect(await group.offerAdmin(['s']), {'s': CardResult.sent});
    expect(
      (await group.setAdmin(users.last, enabled: false)).role,
      CommunityRole.subscriber,
    );
    expect(log, hasLength(3));
  });
  test(
    'guest, subscriber and channel administrator rights stay distinct',
    () async {
      for (final role in ['subscriber', 'admin']) {
        await open(type: 'channel', role: role);
        expect(group.canViewParticipants, role == 'admin');
        await expectLater(group.offerAdmin(['other']), fails);
        if (role == 'subscriber')
          await expectLater(group.participants(), fails);
      }
      await expectLater(open(type: 'channel', role: 'member'), fails);
      await expectLater(open(type: 'private'), fails);
    },
  );
  for (final problem in [
    'cursor',
    'duplicate',
    'role',
    'revoked',
    'wrong type',
    'logout',
  ]) {
    test('participant list fails closed on $problem', () async {
      await open(
        serve: (r) async {
          if (log.length == 1)
            return json({
              'items': [participant('a', 'member')],
              'next_cursor': 'next',
            });
          if (problem == 'role') demote();
          if (problem == 'revoked')
            chats.observe(
              const RealtimeFrame('chat.removed', {
                'chat_id': 'room',
                'reason': 'removed_by_admin',
              }),
            );
          if (problem == 'logout') await chats.api.revokeRealtimeSession();
          return json({
            'items': [
              participant(
                problem == 'duplicate' ? 'a' : 'b',
                problem == 'wrong type' ? 'subscriber' : 'member',
              ),
            ],
            'next_cursor': problem == 'cursor' ? 'next' : null,
          });
        },
      );
      await expectLater(group.participants(), fails);
      expect(log, hasLength(2));
    });
  }
  test('membership and stale management actions cannot race or use a foreign participant', () async {
    final delayed = Completer<http.Response>();
    await open(
      serve: (r) async => r.method == 'GET'
          ? json({
              'items': [participant('a', 'member')],
              'next_cursor': null,
            })
          : delayed.future,
    );
    final member = (await group.participants()).single;
    final other = await chats.community('room');
    await expectLater(other.remove(member), fails);
    final action = group.setAdmin(member, enabled: true);
    await expectLater(other.inviteMembers(['b']), fails);
    demote();
    delayed.complete(json(participant('a', 'admin')));
    await expectLater(action, fails);
    await expectLater(group.remove(member), fails);
    expect(log, hasLength(2));
  });
}
