import 'dart:async';

import 'chat_realtime.dart';
import 'chat_photo.dart';
import 'history_cache.dart';
import 'demo_chats.dart';
import 'phone_numbers.dart';
import 'sanction.dart';
import 'vibic_api.dart';
import 'vibic_link.dart';

part 'message_actions.dart';
part 'community.dart';

final _usernamePrefix = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{2,31}$');

bool canSearchUsers(String query) =>
    normalizePhoneNumber(query) != null ||
    _usernamePrefix.hasMatch(
      query.startsWith('@') ? query.substring(1) : query,
    );

class MessagePage {
  const MessagePage(
    this.messages, {
    required this.hasOlder,
    required this.hasNewer,
  });

  final List<PreviewMessage> messages;
  final bool hasOlder;
  final bool hasNewer;
}

class ChatMessageChange {
  const ChatMessageChange(this.id, this.eventSeq, this.message);

  final String id;
  final int eventSeq;
  final PreviewMessage? message;
}

/// May be shown only in the session that fetched this preview. A URL never
/// implies consent to join or to accept a channel administrator role.
class InvitePreview {
  const InvitePreview._(
    this._source,
    this._generation,
    this._link,
    this.chatId,
    this.name,
    this.isAdminOffer,
    this.memberCount,
    this.isMember,
    this.expiresAt,
  );
  final ChatApi _source;
  final int _generation;
  final InvitationLink _link;
  final String chatId, name;
  final int memberCount;
  final bool isAdminOffer, isMember;
  final DateTime expiresAt;
}

class ChatApi {
  ChatApi(this.api) : realtime = api.hasRealtime ? ChatRealtime(api) : null;

  final VibicApi api;
  late final photos = PhotoLoader(api, mediaUrl);
  final ChatRealtime? realtime;
  HistoryCache? get local =>
      api.activeSession == null ? null : api.historyCache;
  final _communityWrites = <String>{};
  final _roleRevision = <String, int>{};
  final _checkingMembership = <String>{};
  final _changingMembership = <String>{};
  final _accessRevision = <String, int>{};

  void observe(RealtimeFrame frame) {
    if (frame.type == 'chat.removed' ||
        frame.type == 'message.deleted' ||
        (frame.type == 'chat.updated' &&
            frame.payload['cleared_seq'] is int &&
            frame.payload['cleared_seq'] > 0)) {
      _mediaRevision++;
      photos.invalidate();
    }
    final cache = local;
    final id = frame.chatId;
    if (id == null) return;
    if (frame.type == 'chat.updated' && frame.payload.containsKey('my_role')) {
      _roleRevision[id] = (_roleRevision[id] ?? 0) + 1;
    }
    if (frame.type == 'chat.removed' &&
        const {
          'self_left',
          'removed_by_admin',
          'chat_deleted',
          'channel_banned',
        }.contains(frame.payload['reason'])) {
      _accessRevision[id] = (_accessRevision[id] ?? 0) + 1;
      unawaited(cache?.revoke(id));
    } else if (cache == null) {
      return;
    } else if (frame.type == 'chat.updated') {
      final cleared = frame.payload['cleared_seq'];
      if (cleared is int && cleared > 0)
        unawaited(cache.advance(id, cleared: cleared));
    } else if (const {
      'message.new',
      'message.edited',
      'message.deleted',
    }.contains(frame.type)) {
      final change = messageChange(frame, readByOthers: 0);
      if (change != null) unawaited(cache.advance(id, event: change.eventSeq));
    }
  }

  // Run only after both chat types and all cursor pages were accepted.
  Future<void> reconcileCache(List<PreviewChat> chats) async {
    final cache = local;
    if (cache == null) return;
    final session = api.activeSession;
    final missing = cache.savedIds;
    for (final chat in chats) {
      final id = chat.serverId;
      if (id == null) continue;
      missing.remove(id);
      if (_checkingMembership.contains(id))
        _accessRevision[id] = (_accessRevision[id] ?? 0) + 1;
      unawaited(cache.confirm(chat));
    }
    for (final id in missing) {
      cache.suspend(id);
    }
    for (final id in missing) {
      if (api.activeSession != session) return;
      if (!_checkingMembership.add(id)) continue;
      final revision = _accessRevision[id];
      try {
        final current = await getChat(id);
        if (api.activeSession == session && revision == _accessRevision[id])
          await cache.confirm(current);
      } on VibicProblem catch (e) {
        if (e.status == 404 &&
            api.activeSession == session &&
            revision == _accessRevision[id])
          await cache.revoke(id);
      } finally {
        _checkingMembership.remove(id);
      }
    }
  }

  int _mediaRevision = 0;
  final _mediaRequests = <(String, int, int), Future<Uri>>{};

  Future<List<PreviewChat>> list() async {
    final lists = await Future.wait([_list(), _list(channels: true)]);
    return _decodeChatData(() {
      final items = {
        for (final item in lists.expand((list) => list)) item['id']: item,
      }.values.toList()..sort((a, b) => _activity(b).compareTo(_activity(a)));
      return items.map(_chat).toList();
    });
  }

  // Keep malformed payloads out of UI state, including nested field casts.
  T _decodeChatData<T>(T Function() parse) {
    try {
      return parse();
    } on TypeError {
      throw const VibicProblem('Сервер вернул неверные данные чата.');
    }
  }

  Future<List<VibicJson>> _list({bool channels = false}) async {
    final items = <VibicJson>[];
    final seenCursors = <String>{};
    String? cursor;
    do {
      final json = await api.authorized(
        'GET',
        '/chats',
        query: {
          if (channels) 'type': 'channel',
          if (cursor != null) 'cursor': cursor,
        },
      );
      cursor = _decodeChatData(() {
        items.addAll((json['items'] as List).cast<VibicJson>());
        return json['next_cursor'] as String?;
      });
      if (cursor != null && !seenCursors.add(cursor)) {
        throw const VibicProblem('Не удалось загрузить список чатов целиком.');
      }
    } while (cursor != null);
    return items;
  }

  Future<MessagePage> history(
    String chatId, {
    int? before,
    int? after,
    int? around,
    int readByOthers = 0,
  }) async {
    if ([before, after, around].whereType<int>().length > 1) {
      throw ArgumentError('Only one history cursor is allowed.');
    }
    final json = await api.authorized(
      'GET',
      '/chats/$chatId/messages',
      query: {
        if (before != null) 'before_seq': '$before',
        if (after != null) 'after_seq': '$after',
        if (around != null) 'around_seq': '$around',
      },
    );
    return _decodeChatData(() {
      final messages = <PreviewMessage>[];
      final ids = <String>{};
      var previous = after ?? 0;
      for (final item in (json['items'] as List).cast<VibicJson>()) {
        final seq = item['seq'] as int;
        final id = item['id'] as String;
        if ((item.containsKey('chat_id') && item['chat_id'] != chatId) ||
            !validResourceId(id) ||
            !ids.add(id) ||
            seq <= previous ||
            (before != null && seq >= before)) {
          throw const VibicProblem('Сервер вернул неверную историю чата.');
        }
        previous = seq;
        messages.add(_message(item, readByOthers: readByOthers));
      }
      return MessagePage(
        messages,
        hasOlder: json['has_more_before'] as bool? ?? false,
        hasNewer: json['has_more_after'] as bool? ?? false,
      );
    });
  }

  Future<void> markRead(String chatId, int seq) async {
    if (seq <= 0) throw ArgumentError.value(seq, 'seq');
    await api.authorized('POST', '/chats/$chatId/read', body: {'seq': seq});
  }

  ChatMessageChange? messageChange(
    RealtimeFrame frame, {
    required int readByOthers,
  }) {
    if (frame.chatId == null) return null;
    switch (frame.type) {
      case 'message.new':
      case 'message.edited':
        final message = frame.message;
        if (message == null ||
            message['id'] is! String ||
            message['seq'] is! int ||
            message['event_seq'] is! int ||
            !validResourceId(message['id']) ||
            message['seq'] <= 0 ||
            message['event_seq'] <= 0) {
          return null;
        }
        try {
          return ChatMessageChange(
            message['id'] as String,
            message['event_seq'] as int,
            _message(message, readByOthers: readByOthers),
          );
        } on TypeError {
          // Ignore invalid frames without advancing the event cursor.
          return null;
        }
      case 'message.deleted':
        final payload = frame.payload;
        if (payload case {
          'message_id': final String id,
          'event_seq': final int seq,
        }) {
          if (!validResourceId(id) || seq <= 0 || frame.message != null)
            return null;
          return ChatMessageChange(id, seq, null);
        }
        return null;
      default:
        return null;
    }
  }

  Future<({List<ChatMessageChange> items, bool hasMore})> changes(
    String chatId, {
    required int since,
    required int readByOthers,
  }) async {
    final json = await api.authorized(
      'GET',
      '/chats/$chatId/changes',
      query: {'since': '$since'},
    );
    return _decodeChatData(() {
      // Validate the entire page before the view can apply it or advance since.
      const invalid = VibicProblem('Сервер вернул неверную историю чата.');
      final changes = <ChatMessageChange>[];
      var previous = since;
      final items = json['items'] as List;
      if (items.length > 500 || (items.isEmpty && json['has_more'] == true))
        throw invalid;
      for (final item in items.cast<VibicJson>()) {
        final id = item['message_id'] as String;
        final event = item['event_seq'] as int;
        final deleted = item['deleted'] as bool;
        final message = item['message'] as VibicJson?;
        // Gaps can be legitimate after clear. Reversed or duplicate sequence
        // numbers cannot advance the cursor or authorize a tombstone.
        if (!validResourceId(id) ||
            event <= previous ||
            !item.containsKey('message') ||
            deleted != (message == null)) {
          throw invalid;
        }
        previous = event;
        if (message != null &&
            (message['seq'] is! int ||
                message['seq'] <= 0 ||
                message['id'] != id ||
                message['chat_id'] != chatId ||
                message['event_seq'] != event)) {
          throw invalid;
        }
        changes.add(
          ChatMessageChange(
            id,
            event,
            message == null
                ? null
                : _message(message, readByOthers: readByOthers),
          ),
        );
      }
      return (items: changes, hasMore: json['has_more'] as bool);
    });
  }

  Future<PreviewMessage> send(
    String chatId,
    String requestId,
    VibicJson message, {
    UploadCancellation? cancellation,
  }) async {
    if (!validResourceId(chatId))
      throw const VibicProblem('Не удалось открыть чат.');
    if (message.containsKey('client_message_id')) {
      throw ArgumentError('Use the request ID parameter');
    }
    final json = await api.authorized(
      'POST',
      '/chats/$chatId/messages',
      body: {'client_message_id': requestId, ...message},
      expectedStatuses: const {200, 201},
      cancellation: cancellation,
    );
    return _decodeChatData(() {
      // A success status alone must not remove an unacknowledged draft.
      final wrongText =
          message['type'] == 'text' &&
          (json['type'] != 'text' ||
              json['is_mine'] != true ||
              json['content'] != message['content'] ||
              (json['attachments'] != null &&
                  (json['attachments'] as List).isNotEmpty));
      if (wrongText ||
          (json.containsKey('chat_id') && json['chat_id'] != chatId) ||
          !validResourceId(json['id'] as String) ||
          (json['seq'] as int) <= 0) {
        throw const VibicProblem(
          'Сервер вернул неверное подтверждение сообщения.',
        );
      }
      return _message(json);
    });
  }

  static const _invalidUser = VibicProblem(
    'Сервер вернул неверные данные пользователя.',
  );

  PreviewChat _person(Object? row) {
    if (row is! VibicJson) throw _invalidUser;
    final id = row['id'], firstName = row['first_name'];
    if (id is! String ||
        !validResourceId(id) ||
        firstName is! String ||
        firstName.trim().isEmpty ||
        (row['deleted'] ?? false) != false ||
        (row['is_service'] ?? false) != false)
      throw _invalidUser;
    final person = _decodeChatData(() => userPreview(row));
    if (person.avatarId != null && !validResourceId(person.avatarId!))
      throw _invalidUser;
    return person;
  }

  Future<List<PreviewChat>> search(String query) async {
    final value = query.trim();
    if (normalizePhoneNumber(value) case final phone?) {
      final user = await _lookupPhone(phone);
      return user == null ? [] : [user];
    }
    final username = value.startsWith('@') ? value.substring(1) : value;
    if (!_usernamePrefix.hasMatch(username)) {
      throw const VibicProblem(
        'Введите номер телефона или начало username от трёх символов.',
      );
    }
    final json = await api.authorized(
      'GET',
      '/users/search',
      query: {'username': username},
    );
    final rows = json['items'];
    if (rows is! List || rows.length > 20 || json['next_cursor'] != null)
      throw _invalidUser;
    final seen = <String>{};
    return rows.map((row) {
      final person = _person(row);
      if (!seen.add(person.peerId!) ||
          person.username?.toLowerCase().startsWith(username.toLowerCase()) !=
              true) {
        throw _invalidUser;
      }
      return person;
    }).toList();
  }

  Future<PreviewChat?> _lookupPhone(String phone) async {
    try {
      return _person(
        await api.authorized('POST', '/users/lookup', body: {'phone': phone}),
      );
    } on VibicProblem catch (error) {
      if (error.status == 404) return null;
      rethrow;
    }
  }

  Future<PreviewChat> openByPhone(String phone) async {
    final number = normalizePhoneNumber(phone);
    if (number == null) throw const VibicProblem('Проверьте номер телефона.');
    final user = await _lookupPhone(number);
    if (user == null) {
      throw const VibicProblem('Пользователь Vibic по этому номеру не найден.');
    }
    return openPrivate(user.peerId!);
  }

  Future<PreviewChat> openPrivate(String userId) async {
    if (!validResourceId(userId)) throw _invalidUser;
    final data = await api.authorized(
      'POST',
      '/chats/private',
      body: {'user_id': userId},
    );
    final chat = _decodeChatData(() => _chat(data));
    if (data['type'] != 'private' ||
        chat.peerId != userId ||
        !validResourceId(chat.serverId!)) {
      throw const VibicProblem(
        'Не удалось открыть чат с выбранным пользователем.',
      );
    }
    return chat;
  }

  final _pendingInvites = <String>{};
  static const _invalidInvite = VibicProblem(
    'Не удалось проверить приглашение.',
  );
  static const _expiredInvite = VibicProblem(
    'Срок приглашения истёк.',
    status: 410,
    code: 'invite_expired',
  );

  Future<InvitePreview> previewInvite(InvitationLink link) async {
    final generation = api.sessionGeneration;
    final data = await api.authorized(
      'GET',
      '/invites/${link.token}',
      expectedStatuses: const {200},
    );
    final chat = data['chat'], role = data['role'], expiry = data['expires_at'];
    final expires = expiry is String ? DateTime.tryParse(expiry) : null;
    if (chat is! VibicJson ||
        data['is_member'] is! bool ||
        expires == null ||
        !expires.isUtc)
      throw _invalidInvite;
    final admin = role == 'admin';
    if (admin
        ? chat['type'] != 'channel'
        : role != 'member' || chat['type'] != 'group')
      throw _invalidInvite;
    final count = chat[admin ? 'subscriber_count' : 'member_count'],
        id = chat['id'],
        name = chat['name'];
    if (id is! String ||
        !validResourceId(id) ||
        name is! String ||
        name.trim().isEmpty ||
        count is! int ||
        count < 0)
      throw _invalidInvite;
    if (!expires.isAfter(DateTime.now())) throw _expiredInvite;
    return InvitePreview._(
      this,
      generation,
      link,
      id,
      name,
      admin,
      count,
      data['is_member'],
      expires,
    );
  }

  Future<T> _inviteDecision<T>(
    InvitePreview invite,
    Future<T> Function(String path) act,
  ) async {
    if (!identical(invite._source, this) ||
        invite._generation != api.sessionGeneration ||
        api.activeSession == null)
      throw _invalidInvite;
    if (!invite.expiresAt.isAfter(DateTime.now())) throw _expiredInvite;
    final token = invite._link.token;
    if (!_pendingInvites.add(token))
      throw const VibicProblem('Дождитесь завершения операции.');
    try {
      return await act('/invites/$token');
    } finally {
      _pendingInvites.remove(token);
    }
  }

  Future<PreviewChat> acceptInvite(InvitePreview invite) =>
      _inviteDecision(invite, (path) async {
        final revision = _accessRevision[invite.chatId];
        final data = await api.authorized(
          'POST',
          '$path/join',
          expectedStatuses: const {200},
        );
        final role = data['my_role'];
        if (revision != _accessRevision[invite.chatId] ||
            data['type'] != (invite.isAdminOffer ? 'channel' : 'group') ||
            !(invite.isAdminOffer
                    ? const {'admin', 'owner'}
                    : const {'member', 'admin', 'owner'})
                .contains(role))
          throw _invalidInvite;
        final joined = _details(invite.chatId, data);
        _accessRevision[invite.chatId] = (revision ?? 0) + 1;
        unawaited(local?.confirm(joined));
        return joined;
      });

  Future<void> declineInviteCard(InvitePreview invite) =>
      _inviteDecision(invite, (path) async {
        await api.authorized(
          'POST',
          '$path/decline',
          expectedStatuses: const {204},
        );
      });

  /// Resolve an exact name without creating a private conversation or joining.
  Future<PreviewChat> resolveUsername(UsernameLink link) async {
    final username = link.username;
    if (!RegExp(r'^[a-z_][a-z0-9_]{4,31}$').hasMatch(username))
      throw _invalidUser;
    final json = await api.authorized(
      'GET',
      '/usernames/$username',
      expectedStatuses: const {200},
    );
    if (json['type'] == 'user' && !json.containsKey('channel')) {
      final person = _person(json['user']);
      if (person.username?.toLowerCase() != username) throw _invalidUser;
      return person;
    }
    final channel = json['channel'];
    if (json['type'] != 'channel' ||
        json.containsKey('user') ||
        channel is! VibicJson ||
        channel['type'] != 'channel' ||
        channel['id'] is! String ||
        !validResourceId(channel['id']) ||
        channel['name'] is! String ||
        (channel['name'] as String).trim().isEmpty ||
        channel['username'] is! String ||
        (channel['username'] as String).toLowerCase() != username) {
      throw const VibicProblem('Не удалось проверить ссылку на вайб.');
    }
    final chat = _details(channel['id'], channel);
    if (chat.avatarId != null && !validResourceId(chat.avatarId!))
      throw _invalidUser;
    return chat;
  }

  Future<List<PreviewChat>> searchChannels(String query) async {
    if (VibicLink.looksLikeLink(query)) {
      final link = VibicLink.parse(query);
      if (link is! UsernameLink) return const [];
      try {
        final chat = await resolveUsername(link);
        return chat.isChannel ? [chat] : const [];
      } on VibicProblem catch (e) {
        if (e.status == 404) return const [];
        rethrow;
      }
    }
    final value = query.trim();
    final size = value.runes.length;
    if (size < 3 || size > 64) {
      throw const VibicProblem('Введите от 3 до 64 символов.');
    }
    final data = await api.authorized(
      'GET',
      '/channels/search',
      query: {'q': value},
    );
    const invalid = VibicProblem('Сервер вернул неверные данные вайбов.');
    final rows = data['items'];
    if (rows is! List || rows.length > 20 || data['next_cursor'] != null)
      throw invalid;
    final seen = <String>{};
    final items = <PreviewChat>[];
    for (final row in rows) {
      if (row is! VibicJson || row['type'] != 'channel') throw invalid;
      final id = row['id'], name = row['name'], username = row['username'];
      final count = row['subscriber_count'], avatar = row['avatar'];
      if (id is! String ||
          !validResourceId(id) ||
          !seen.add(id) ||
          name is! String ||
          name.trim().isEmpty ||
          username is! String ||
          username.trim().isEmpty ||
          count is! int ||
          count < 0 ||
          row['is_subscribed'] is! bool ||
          (avatar != null && (avatar is! VibicJson || avatar['id'] is! String)))
        throw invalid;
      // The search response cannot grant posting rights. Resolve the full chat first.
      items.add(
        PreviewChat(
          name: name,
          preview: '@$username',
          time: '',
          serverId: id,
          username: username,
          initials: chatInitials(name),
          avatarId: avatar?['id'] as String?,
          type: ChatType.community,
          isChannel: true,
          isGuest: row['is_subscribed'] == false,
          canSend: false,
        ),
      );
    }
    return items;
  }

  Future<PreviewChat> openChannel(String id) async {
    final chat = await getChat(id);
    if (!chat.isChannel) throw const VibicProblem('Не удалось открыть вайб.');
    return chat;
  }

  Future<PreviewChat> resolveNotification(String chatId) => getChat(chatId);

  Future<PreviewChat> getChat(String chatId) async {
    if (!validResourceId(chatId))
      throw const VibicProblem('Не удалось открыть чат.');
    final revision = _accessRevision[chatId];
    final json = await api.authorized(
      'GET',
      '/chats/${Uri.encodeComponent(chatId)}',
      expectedStatuses: const {200},
    );
    if (revision != _accessRevision[chatId]) {
      throw const VibicProblem('Доступ к чату изменился.');
    }
    return _details(chatId, json);
  }

  PreviewChat _details(String chatId, VibicJson json) {
    if (json['id'] != chatId ||
        !const {'private', 'group', 'channel'}.contains(json['type'])) {
      throw const VibicProblem('Не удалось открыть чат.');
    }
    if (json['type'] == 'channel' &&
        (!json.containsKey('my_role') ||
            !const {
              null,
              'subscriber',
              'admin',
              'owner',
            }.contains(json['my_role']))) {
      throw const VibicProblem('Не удалось проверить права в вайбе.');
    }
    return _decodeChatData(() => _chat(json));
  }

  Future<T> _changeMembership<T>(
    PreviewChat chat,
    Future<T> Function(String id) operation,
  ) async {
    final id = chat.serverId;
    if (id == null || !validResourceId(id) || chat.type != ChatType.community) {
      throw const VibicProblem('Не удалось проверить доступ к чату.');
    }
    if (_communityWrites.contains(id) || !_changingMembership.add(id)) {
      throw const VibicProblem('Дождитесь завершения операции.');
    }
    try {
      return await operation(id);
    } finally {
      _changingMembership.remove(id);
    }
  }

  Future<PreviewChat> joinChannel(PreviewChat channel) =>
      _changeMembership(channel, (id) async {
        if (!channel.isChannel)
          throw const VibicProblem('Требуется приглашение в группу.');
        final revision = _accessRevision[id];
        final result = await api.authorized(
          'PUT',
          '/chats/${Uri.encodeComponent(id)}/membership',
          expectedStatuses: const {200},
        );
        final joined = _details(id, result);
        if (!joined.isChannel ||
            joined.isGuest ||
            revision != _accessRevision[id]) {
          throw const VibicProblem('Не удалось подтвердить подписку.');
        }
        _accessRevision[id] = (revision ?? 0) + 1;
        unawaited(local?.confirm(joined));
        return joined;
      });

  /// Call only after explicit confirmation. Leaving may revoke an admin role
  /// or delete a group when the last member leaves (B6, B11, C4).
  Future<void> leaveChat(PreviewChat chat) =>
      _changeMembership(chat, (id) async {
        if (chat.isGuest) throw const VibicProblem('Подписка не найдена.');
        await api.authorized(
          'DELETE',
          '/chats/${Uri.encodeComponent(id)}/membership',
          expectedStatuses: const {204},
        );
        _accessRevision[id] = (_accessRevision[id] ?? 0) + 1;
        _mediaRevision++;
        photos.invalidate();
        await local?.revoke(id);
      });

  void _validateDetails(String name, String description) {
    if (name.isEmpty || name.runes.length > 128) {
      throw const VibicProblem('Введите название от 1 до 128 символов.');
    }
    if (description.runes.length > 255) {
      throw const VibicProblem(
        'В описании должно быть не больше 255 символов.',
      );
    }
  }

  PreviewChat _createdChat(Object? row, {String? username}) {
    const invalid = VibicProblem(
      'Не удалось подтвердить создание. Проверьте список чатов.',
    );
    if (row is! VibicJson ||
        row['type'] != (username == null ? 'group' : 'channel') ||
        row['id'] is! String ||
        !validResourceId(row['id'] as String) ||
        row['name'] is! String ||
        (row['name'] as String).trim().isEmpty ||
        (username != null &&
            (row['username'] != username || row['my_role'] != 'owner'))) {
      throw invalid;
    }
    return _decodeChatData(() => _chat(row));
  }

  // A created group is still usable when the invite receipt is incomplete.
  // Never encourage repeating the creation POST in that case.
  Future<({PreviewChat chat, int? skipped})> createGroup({
    required String name,
    required String description,
    required List<String> invitees,
  }) async {
    name = name.trim();
    description = description.trim();
    _validateDetails(name, description);
    final ids = invitees.toSet();
    if (invitees.length > 50 ||
        ids.length != invitees.length ||
        !ids.every(validResourceId) ||
        ids.contains(api.activeSession?.account)) {
      throw const VibicProblem(
        'Проверьте список участников. Можно пригласить до 50 человек.',
      );
    }
    final result = await api.authorized(
      'POST',
      '/chats/group',
      body: {
        'name': name,
        if (description.isNotEmpty) 'description': description,
        'invite_user_ids': ids.toList(),
      },
    );
    return (
      chat: _createdChat(result['chat']),
      skipped: _cardResults(
        result['invites'],
        ids,
      )?.values.where((v) => v != CardResult.sent).length,
    );
  }

  Future<PreviewChat> createChannel({
    required String name,
    required String username,
    required String description,
  }) async {
    name = name.trim();
    description = description.trim();
    _validateDetails(name, description);
    username = username.trim().toLowerCase();
    if (!RegExp(r'^[a-z_][a-z0-9_]{4,31}$').hasMatch(username)) {
      throw const VibicProblem('Проверьте публичное имя вайба.');
    }
    final data = await api.authorized(
      'POST',
      '/chats/channel',
      body: {
        'name': name,
        'username': username,
        if (description.isNotEmpty) 'description': description,
      },
    );
    return _createdChat(data, username: username);
  }

  Future<void> setMuted(String chatId, bool muted) async {
    if (!validResourceId(chatId))
      throw const VibicProblem('Не удалось открыть чат.');
    await api.authorized(
      muted ? 'PUT' : 'DELETE',
      '/chats/${Uri.encodeComponent(chatId)}/mute',
      expectedStatuses: const {204},
    );
  }

  // Coalesce concurrent lookups only. A later open must check current rights.
  Future<Uri> mediaUrl(String id) async {
    const invalid = VibicProblem('Сервер вернул неверную ссылку на медиа.');
    if (!validResourceId(id)) throw invalid;
    final key = (id, api.sessionGeneration, _mediaRevision);
    return _mediaRequests.putIfAbsent(key, () async {
      try {
        for (var attempt = 0; attempt < 2; attempt++) {
          final json = await api.authorized(
            'GET',
            '/media/${Uri.encodeComponent(id)}/url',
          );
          if (key.$2 != api.sessionGeneration || key.$3 != _mediaRevision) {
            throw const VibicProblem(
              'Доступ к файлу изменился. Откройте его ещё раз.',
            );
          }
          final link = mediaEndpoint(json['url'], testStand: api.testStand);
          final raw = json['expires_at'];
          final until = raw is String ? DateTime.tryParse(raw) : null;
          if (link == null || until == null) throw invalid;
          if (until.isAfter(DateTime.now().add(const Duration(seconds: 2))))
            return link;
        }
        throw const VibicProblem('Срок действия ссылки на файл истёк.');
      } finally {
        _mediaRequests.remove(key);
      }
    });
  }
}

String displayName(VibicJson? user) {
  if (user == null) return 'Пользователь';
  if (user['deleted'] == true) return 'Удалённый пользователь';
  final name = [
    user['first_name'],
    user['last_name'],
  ].whereType<String>().where((part) => part.isNotEmpty).join(' ');
  return name.isNotEmpty
      ? name
      : (user['username'] as String? ?? 'Пользователь');
}

String chatInitials(String name) {
  return name
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .take(2)
      .map((word) => String.fromCharCode(word.runes.first))
      .join()
      .toUpperCase();
}

PreviewChat userPreview(VibicJson user) {
  final name = displayName(user);
  final presence = user['presence'] as VibicJson?;
  return PreviewChat(
    name: name,
    preview: '',
    time: '',
    initials: chatInitials(name),
    username: user['username'] as String?,
    phone: user['phone'] as String?,
    online: presence?['online'] == true,
    lastSeen: DateTime.tryParse(presence?['last_seen_at'] as String? ?? '')
        ?.toLocal(),
    bio: user['bio'] as String?,
    peerId: user['id'] as String?,
    avatarId: (user['avatar'] as VibicJson?)?['id'] as String?,
  );
}

DateTime _activity(VibicJson chat) {
  final last = chat['last_message'] as VibicJson?;
  final timestamp = last?['created_at'] ?? chat['created_at'];
  return DateTime.tryParse(timestamp as String? ?? '') ??
      DateTime.fromMillisecondsSinceEpoch(0);
}

String _time(Object? timestamp) {
  final time = DateTime.tryParse(timestamp as String? ?? '')?.toLocal();
  if (time == null) return '';
  return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}

PreviewChat _chat(VibicJson json) {
  final peer = json['peer'] as VibicJson?;
  final last = json['last_message'] as VibicJson?;
  final type = json['type'];
  final name = json['name'] as String? ?? displayName(peer);
  final presence = peer?['presence'] as VibicJson?;
  return PreviewChat(
    name: name,
    preview: last == null ? '' : _messageContent(last),
    time: _time(last?['created_at']),
    type: type == 'private' ? ChatType.personal : ChatType.community,
    isChannel: type == 'channel',
    isGuest:
        type == 'channel' &&
        json.containsKey('my_role') &&
        json['my_role'] == null,
    unread: json['unread_count'] as int? ?? 0,
    initials: chatInitials(name),
    online: presence?['online'] == true || presence?['status'] == 'online',
    lastSeen: DateTime.tryParse(presence?['last_seen_at'] as String? ?? '')
        ?.toLocal(),
    username: (peer?['username'] ?? json['username']) as String?,
    phone: peer?['phone'] as String?,
    bio: (peer?['bio'] ?? json['description']) as String?,
    serverId: json['id'] as String,
    peerId: peer?['id'] as String?,
    avatarId:
        ((peer?['avatar'] ?? json['avatar']) as VibicJson?)?['id'] as String?,
    lastReadSeq: json['last_read_seq'] as int?,
    readByOthers: json['read_by_others_seq'] as int? ?? 0,
    lastEventSeq: json['last_event_seq'] as int?,
    clearedSeq: json['cleared_seq'] as int? ?? 0,
    muted: json['muted'] == true,
    restriction: json['sanction'] == null
        ? null
        : Sanction.parse(json['sanction'])?.message ?? 'Публикации ограничены.',
    canSend:
        json['sanction'] == null &&
        switch (type) {
          'private' =>
            json['block'] == 'none' &&
                peer != null &&
                peer['id'] is String &&
                validResourceId(peer['id'] as String) &&
                (peer['is_service'] ?? false) == false &&
                (peer['deleted'] ?? false) == false &&
                (peer['is_blocked_by_me'] ?? false) == false,
          'channel' => json['my_role'] == 'owner' || json['my_role'] == 'admin',
          'group' => true,
          _ => false,
        },
  );
}

String _messageContent(VibicJson json) {
  final content = json['content'] as String?;
  if (content != null && content.isNotEmpty) return content;
  return switch (json['type']) {
    'album' => 'Фото или видео',
    'voice' => 'Голосовое сообщение',
    'video_note' => 'Видеосообщение',
    'file' => 'Файл',
    'invite' => 'Приглашение',
    'system' => 'Событие в чате',
    _ => 'Сообщение',
  };
}

PreviewMessage _message(VibicJson json, {int readByOthers = 0}) {
  final attachments = (json['attachments'] as List? ?? const [])
      .whereType<VibicJson>();
  final (kind, mediaType) = switch (json['type']) {
    'album'
        when attachments.any(
              (a) => a['kind'] == 'video' && a['blocked'] != true,
            ) &&
            !attachments.any(
              (a) => a['kind'] == 'image' && a['blocked'] != true,
            ) =>
      ('video', MessageType.video),
    'album' => ('image', MessageType.photo),
    'voice' => ('voice', MessageType.voice),
    'video_note' => ('video_note', MessageType.videoNote),
    _ => (null, MessageType.text),
  };
  final media = attachments
      .where(
        (attachment) =>
            attachment['kind'] == kind &&
            attachment['blocked'] != true &&
            attachment['id'] is String,
      )
      .firstOrNull;
  final type = media == null ? MessageType.text : mediaType;
  final preview = media?['thumbnail'];
  final previewId = preview is VibicJson ? preview['id'] : null;
  final outgoing = json['is_mine'] == true;
  final seq = json['seq'] as int;
  final duration = media?['duration_ms'] as int?;
  final forwarded = json['forwarded_from'] as VibicJson?;
  return PreviewMessage(
    attachments.isNotEmpty &&
            attachments.every((item) => item['blocked'] == true)
        ? 'Файл заблокирован'
        : _messageContent(json),
    _time(json['created_at']),
    type: type,
    canForward: switch (json['type']) {
      'text' => attachments.isEmpty,
      'album' || 'file' || 'voice' || 'video_note' =>
        attachments.isNotEmpty &&
            attachments.length == (json['attachments'] as List).length &&
            attachments.every(
              (item) =>
                  item['blocked'] == false &&
                  item['id'] is String &&
                  validResourceId(item['id']),
            ),
      _ => false,
    },
    outgoing: outgoing,
    read: outgoing && seq <= readByOthers,
    forwardedFrom: switch (forwarded?['type']) {
      'user' => displayName(forwarded?['user'] as VibicJson?),
      'channel' => (forwarded?['channel'] as VibicJson?)?['name'] as String?,
      _ => null,
    },
    createdAt: DateTime.tryParse(json['created_at'] as String? ?? '')
        ?.toLocal(),
    serverId: json['id'] as String,
    serverSeq: seq,
    serverEventSeq: json['event_seq'] as int?,
    thumbnailId:
        type == MessageType.videoNote &&
            previewId is String &&
            validResourceId(previewId) &&
            previewId != media?['id']
        ? previewId
        : null,
    mediaId: type == MessageType.text ? null : media?['id'] as String?,
    duration: duration == null ? null : Duration(milliseconds: duration),
    waveform: (media?['waveform'] as List? ?? const [])
        .whereType<num>()
        .map((sample) => sample.clamp(0, 255) / 255)
        .toList(),
  );
}
