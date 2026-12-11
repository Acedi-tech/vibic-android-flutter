import 'demo_chats.dart';
import 'vibic_api.dart';

class MessagePage {
  const MessagePage(this.messages, {required this.hasOlder});

  final List<PreviewMessage> messages;
  final bool hasOlder;
}

class ChatApi {
  ChatApi(this.api);

  final VibicApi api;
  final _mediaLinks = <String, ({Uri url, DateTime expiresAt})>{};
  final _mediaRequests = <String, Future<Uri>>{};

  Future<List<PreviewChat>> list() async {
    final lists = await Future.wait([_list(), _list(channels: true)]);
    final items = {
      for (final item in lists.expand((list) => list)) item['id']: item,
    }.values.toList()..sort((a, b) => _activity(b).compareTo(_activity(a)));
    return items.map(_chat).toList();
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
      items.addAll((json['items'] as List).cast<VibicJson>());
      cursor = json['next_cursor'] as String?;
    } while (cursor != null && seenCursors.add(cursor));
    return items;
  }

  Future<MessagePage> history(
    String chatId, {
    int? before,
    int readByOthers = 0,
  }) async {
    final json = await api.authorized(
      'GET',
      '/chats/$chatId/messages',
      query: {if (before != null) 'before_seq': '$before'},
    );
    return MessagePage(
      (json['items'] as List)
          .cast<VibicJson>()
          .map((message) => _message(message, readByOthers: readByOthers))
          .toList(),
      hasOlder: json['has_more_before'] == true,
    );
  }

  Future<PreviewMessage> send(
    String chatId,
    String requestId,
    VibicJson message,
  ) async => _message(
    await api.authorized(
      'POST',
      '/chats/$chatId/messages',
      body: {'client_message_id': requestId, ...message},
    ),
  );

  Future<List<VibicJson>> search(String query) async {
    final phone = query.replaceAll(RegExp(r'[\s()-]'), '');
    if (RegExp(r'^\+?\d{10,15}$').hasMatch(phone)) {
      final normalized = switch (phone) {
        final value when value.length == 10 => '+7$value',
        final value when value.length == 11 && value.startsWith('8') =>
          '+7${value.substring(1)}',
        final value when value.startsWith('+') => value,
        _ => '+$phone',
      };
      try {
        return [
          await api.authorized(
            'POST',
            '/users/lookup',
            body: {'phone': normalized},
          ),
        ];
      } on VibicProblem catch (error) {
        if (error.status == 404) return [];
        rethrow;
      }
    }
    final username = query.startsWith('@') ? query.substring(1) : query;
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]{2,31}$').hasMatch(username)) {
      throw const VibicProblem(
        'Введите номер телефона или начало ника от трёх символов.',
      );
    }
    final json = await api.authorized(
      'GET',
      '/users/search',
      query: {'username': username},
    );
    return (json['items'] as List).cast<VibicJson>();
  }

  Future<PreviewChat> openPrivate(String userId) async => _chat(
    await api.authorized('POST', '/chats/private', body: {'user_id': userId}),
  );

  Future<({PreviewChat chat, int skipped})> createGroup({
    required String name,
    required String description,
    required List<String> invitees,
  }) async {
    final result = await api.authorized(
      'POST',
      '/chats/group',
      body: {
        'name': name,
        if (description.isNotEmpty) 'description': description,
        'invite_user_ids': invitees,
      },
    );
    final invites = (result['invites'] as List? ?? const [])
        .whereType<VibicJson>();
    return (
      chat: _chat(result['chat'] as VibicJson),
      skipped: invites.where((invite) => invite['result'] == 'skipped').length,
    );
  }

  Future<PreviewChat> createChannel({
    required String name,
    required String username,
    required String description,
  }) async => _chat(
    await api.authorized(
      'POST',
      '/chats/channel',
      body: {
        'name': name,
        'username': username,
        if (description.isNotEmpty) 'description': description,
      },
    ),
  );

  Future<void> setMuted(String chatId, bool muted) async {
    await api.authorized(muted ? 'PUT' : 'DELETE', '/chats/$chatId/mute');
  }

  Future<Uri> mediaUrl(String id) {
    final cached = _mediaLinks[id];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return Future.value(cached.url);
    }
    return _mediaRequests.putIfAbsent(id, () async {
      try {
        final json = await api.authorized(
          'GET',
          '/media/${Uri.encodeComponent(id)}/url',
        );
        final url = Uri.tryParse(json['url'] as String? ?? '');
        if (url == null || url.scheme != 'https' || url.host.isEmpty) {
          throw const VibicProblem('Сервер вернул неверную ссылку на медиа.');
        }
        final expiresAt = DateTime.tryParse(
          json['expires_at'] as String? ?? '',
        );
        if (expiresAt != null) {
          _mediaLinks[id] = (
            url: url,
            expiresAt: expiresAt.subtract(const Duration(seconds: 10)),
          );
        }
        return url;
      } finally {
        _mediaRequests.remove(id);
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
    readByOthers: json['read_by_others_seq'] as int? ?? 0,
    muted: json['muted'] == true,
    canSend:
        type != 'channel' ||
        json['my_role'] == 'owner' ||
        json['my_role'] == 'admin',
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
    mediaId: type == MessageType.text ? null : media?['id'] as String?,
    duration: duration == null ? null : Duration(milliseconds: duration),
    waveform: (media?['waveform'] as List? ?? const [])
        .whereType<num>()
        .map((sample) => sample.clamp(0, 255) / 255)
        .toList(),
  );
}
