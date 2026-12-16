part of 'chat_api.dart';

enum CardResult { sent, blocked, noPrivateChat, alreadyMember, alreadyInvited }

/// A partial receipt is ambiguous. Never resend automatically to the whole list.
Map<String, CardResult>? _cardResults(Object? rows, Set<String> expected) {
  if (rows is! List || rows.length != expected.length) return null;
  final results = <String, CardResult>{};
  for (final row in rows) {
    if (row is! VibicJson) return null;
    final id = row['user_id'];
    if (id is! String || !expected.contains(id) || results.containsKey(id))
      return null;
    final result = switch ((row['result'], row['reason'])) {
      ('sent', null) => CardResult.sent,
      ('skipped', 'blocked') => CardResult.blocked,
      ('skipped', 'no_private_chat') => CardResult.noPrivateChat,
      ('skipped', 'already_member') => CardResult.alreadyMember,
      ('skipped', 'already_invited') => CardResult.alreadyInvited,
      _ => null,
    };
    if (result == null) return null;
    results[id] = result;
  }
  return Map.unmodifiable(results);
}

enum InviteLifetime {
  hour('1h'),
  day('1d'),
  week('7d');

  const InviteLifetime(this.wire);
  final String wire;
}

enum CommunityRole { owner, admin, member, subscriber }

const _changed = VibicProblem('Права изменились. Откройте чат заново.');
const _invalidPage = VibicProblem('Не удалось проверить ответ сервера.');

extension CommunityAccess on ChatApi {
  /// A public preview or a locally cached chat never grants management rights.
  Future<Community> community(String id) async {
    final session = api.activeSession;
    if (!validResourceId(id) || session == null) throw _changed;
    final revision = (_accessRevision[id], _roleRevision[id]);
    final data = await api.authorized(
      'GET',
      '/chats/${Uri.encodeComponent(id)}',
      expectedStatuses: const {200},
    );
    final channel = data['type'] == 'channel';
    final role = _role(data['my_role'], channel);
    if (api.activeSession != session ||
        data['id'] != id ||
        revision != (_accessRevision[id], _roleRevision[id]) ||
        (!channel && data['type'] != 'group') ||
        role == null)
      throw _changed;
    return Community._(
      this,
      id,
      session.account,
      session.generation,
      revision,
      role,
      channel,
      data['members_can_invite'] == true,
    );
  }
}

CommunityRole? _role(Object? value, bool channel) => switch (value) {
  'owner' => CommunityRole.owner,
  'admin' => CommunityRole.admin,
  'member' when !channel => CommunityRole.member,
  'subscriber' when channel => CommunityRole.subscriber,
  _ => null,
};

class GroupInvite {
  const GroupInvite._(
    this._scope,
    this.id,
    this.url,
    this.creatorId,
    this.expiresAt,
    this.maxUses,
    this.uses,
  );
  final Community _scope;
  final String id, url, creatorId;
  final DateTime expiresAt;
  final int? maxUses;
  final int uses;
  bool get isActive =>
      expiresAt.isAfter(DateTime.now()) && (maxUses == null || uses < maxUses!);
}

class Participant {
  const Participant._(
    this._scope,
    this.id,
    this.name,
    this.role,
    this.joinedAt,
  );
  final Community _scope;
  final String id, name;
  final CommunityRole role;
  final DateTime joinedAt;
}

class Community {
  Community._(
    this._chat,
    this.id,
    this._self,
    this._generation,
    this._revision,
    this.role,
    this.isChannel,
    this._membersCanInvite,
  );

  final ChatApi _chat;
  final String id, _self;
  final int _generation;
  final (int?, int?) _revision;
  final CommunityRole role;
  final bool isChannel, _membersCanInvite;
  String get _path => '/chats/${Uri.encodeComponent(id)}';
  bool get _owner => role == CommunityRole.owner;
  bool get _admin => _owner || role == CommunityRole.admin;
  bool get canManageLinks => !isChannel && _admin;
  bool get canInviteMembers => !isChannel && (_admin || _membersCanInvite);
  bool get canOfferAdmin => isChannel && _owner;

  void _check({bool checkRole = true}) {
    if (_chat.api.activeSession?.generation != _generation ||
        _chat._accessRevision[id] != _revision.$1 ||
        (checkRole && _chat._roleRevision[id] != _revision.$2) ||
        _chat._changingMembership.contains(id))
      throw _changed;
  }

  Future<VibicJson> _write(
    String method,
    String suffix,
    int status, [
    VibicJson? body,
  ]) async {
    _check();
    if (!_chat._communityWrites.add(id))
      throw const VibicProblem('Дождитесь завершения операции.');
    try {
      final data = await _chat.api.authorized(
        method,
        '$_path/$suffix',
        body: body,
        expectedStatuses: {status},
      );
      // A role change can arrive on the socket before the transfer response.
      _check(checkRole: suffix != 'transfer-owner');
      return data;
    } finally {
      _chat._communityWrites.remove(id);
    }
  }

  // Return no partial list if the cursor repeats or access changes between pages.
  Future<List<T>> _list<T>(
    String suffix,
    T Function(VibicJson) parse,
    String Function(T) key,
  ) async {
    final seen = <String>{}, cursors = <String>{};
    final items = <T>[];
    String? cursor;
    do {
      _check();
      final page = await _chat.api.authorized(
        'GET',
        '$_path/$suffix',
        query: {'limit': '100', if (cursor != null) 'cursor': cursor},
        expectedStatuses: const {200},
      );
      _check();
      final rows = page['items'], next = page['next_cursor'];
      if (rows is! List ||
          !page.containsKey('next_cursor') ||
          (next != null &&
              (next is! String ||
                  next.isEmpty ||
                  !cursors.add(next) ||
                  rows.isEmpty))) {
        throw _invalidPage;
      }
      for (final row in rows) {
        if (row is! VibicJson) throw _invalidPage;
        final item = parse(row);
        if (!seen.add(key(item))) throw _invalidPage;
        items.add(item);
      }
      cursor = next as String?;
    } while (cursor != null);
    return List.unmodifiable(items);
  }

  bool get canViewParticipants => !isChannel || _admin;

  Participant _participant(VibicJson data) {
    final row = data['user'], joined = data['joined_at'];
    final user = row is VibicJson ? row['id'] : null;
    final since = joined is String ? DateTime.tryParse(joined) : null;
    final memberRole = _role(data['role'], isChannel);
    if (row is! VibicJson ||
        user is! String ||
        !validResourceId(user) ||
        since == null ||
        memberRole == null)
      throw _invalidPage;
    return Participant._(
      this,
      user,
      _chat._decodeChatData(() => displayName(row)),
      memberRole,
      since,
    );
  }

  Future<List<Participant>> participants() async {
    if (!canViewParticipants) throw _changed;
    return _list('participants', _participant, (p) => p.id);
  }

  bool _other(Participant p) =>
      identical(p._scope, this) &&
      p.id != _self &&
      p.role != CommunityRole.owner;

  bool canRemove(Participant p) =>
      !isChannel &&
      _other(p) &&
      (_owner || (_admin && p.role == CommunityRole.member));

  bool canTransfer(Participant p) =>
      _owner && _other(p) && (!isChannel || p.role == CommunityRole.admin);

  bool canSetAdmin(Participant p, {required bool enabled}) =>
      _owner &&
      _other(p) &&
      (enabled
          ? !isChannel && p.role == CommunityRole.member
          : p.role == CommunityRole.admin);

  Future<Participant> setAdmin(Participant p, {required bool enabled}) async {
    if (!canSetAdmin(p, enabled: enabled)) throw _changed;
    final target = enabled
        ? CommunityRole.admin
        : (isChannel ? CommunityRole.subscriber : CommunityRole.member);
    final data = await _write(
      'PATCH',
      'participants/${Uri.encodeComponent(p.id)}',
      200,
      {'role': target.name},
    );
    final updated = _participant(data);
    if (updated.id != p.id || updated.role != target) throw _invalidPage;
    return updated;
  }

  Future<void> remove(Participant p) async {
    if (!canRemove(p)) throw _changed;
    await _write('DELETE', 'participants/${Uri.encodeComponent(p.id)}', 204);
  }

  /// Only call after explicit confirmation of the recipient and community.
  Future<void> transferOwnership(Participant p) async {
    if (!canTransfer(p)) throw _changed;
    final data = await _write('POST', 'transfer-owner', 200, {'user_id': p.id});
    _chat._roleRevision[id] = (_chat._roleRevision[id] ?? 0) + 1;
    if (data['id'] != id ||
        data['type'] != (isChannel ? 'channel' : 'group') ||
        data['my_role'] != 'admin')
      throw _invalidPage;
  }

  Future<Map<String, CardResult>> inviteMembers(List<String> users) async {
    if (!canInviteMembers) throw _changed;
    return _cards(users);
  }

  /// A channel card proposes administrator privileges, never ordinary membership.
  Future<Map<String, CardResult>> offerAdmin(List<String> users) async {
    if (!canOfferAdmin) throw _changed;
    return _cards(users);
  }

  Future<Map<String, CardResult>> _cards(List<String> users) async {
    final ids = users.toSet();
    if (ids.isEmpty ||
        ids.length > 50 ||
        ids.length != users.length ||
        ids.contains(_self) ||
        !ids.every(validResourceId)) {
      throw const VibicProblem('Проверьте список получателей.');
    }
    final data = await _write('POST', 'invite-cards', 200, {
      'user_ids': ids.toList(),
    });
    return _cardResults(data['items'], ids) ?? (throw _invalidPage);
  }

  GroupInvite _link(VibicJson row) {
    final key = row['id'], url = row['url'], author = row['created_by'];
    final made = row['created_at'],
        expiry = row['expires_at'],
        limit = row['max_uses'],
        uses = row['uses'];
    final creator = author is VibicJson ? author['id'] : null;
    final link = url is String ? VibicLink.parse(url) : null;
    final start = made is String ? DateTime.tryParse(made) : null;
    final end = expiry is String ? DateTime.tryParse(expiry) : null;
    if (key is! String ||
        !validResourceId(key) ||
        creator is! String ||
        !validResourceId(creator) ||
        link is! InvitationLink ||
        row['token'] != link.token ||
        url != 'https://vibic.app/join/${link.token}' ||
        start == null ||
        end == null ||
        !end.isAfter(start) ||
        uses is! int ||
        uses < 0 ||
        !row.containsKey('max_uses') ||
        (limit != null &&
            (limit is! int || !const {1, 10, 100}.contains(limit)))) {
      throw _invalidPage;
    }
    return GroupInvite._(
      this,
      key,
      url as String,
      creator,
      end,
      limit as int?,
      uses,
    );
  }

  Future<GroupInvite> createLink(
    InviteLifetime lifetime, {
    required int? maxUses,
  }) async {
    if (!canManageLinks) throw _changed;
    if (!const {null, 1, 10, 100}.contains(maxUses))
      throw const VibicProblem('Проверьте лимит приглашений.');
    final item = _link(
      await _write('POST', 'invites', 201, {
        'expires_in': lifetime.wire,
        'max_uses': maxUses,
      }),
    );
    if (!item.isActive || item.creatorId != _self || item.maxUses != maxUses)
      throw _invalidPage;
    return item;
  }

  Future<List<GroupInvite>> links() async {
    if (!canManageLinks) throw _changed;
    final items = await _list('invites', _link, (l) => l.id);
    return List.unmodifiable(items.where((item) => item.isActive));
  }

  Future<void> revoke(GroupInvite link) async {
    if (!canManageLinks || !identical(link._scope, this)) throw _changed;
    await _write('DELETE', 'invites/${Uri.encodeComponent(link.id)}', 204);
  }
}
