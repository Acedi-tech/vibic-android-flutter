import 'demo_chats.dart';
import 'vibic_api.dart';

class MessagePage {
  const MessagePage(this.messages, {required this.hasOlder});

  final List<PreviewMessage> messages;
  final bool hasOlder;
}

class ChatApi {
  const ChatApi(this.api);

  final VibicApi api;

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

  Future<MessagePage> history(String chatId, {int? before}) async {
    final json = await api.authorized(
      'GET',
      '/chats/$chatId/messages',
      query: {if (before != null) 'before_seq': '$before'},
    );
    return MessagePage(
      (json['items'] as List).cast<VibicJson>().map(_message).toList(),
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
  return PreviewChat(
    name: json['name'] as String? ?? displayName(peer),
    preview: last == null ? '' : _messageContent(last),
    time: _time(last?['created_at']),
    type: type == 'private' ? ChatType.personal : ChatType.community,
    unread: json['unread_count'] as int? ?? 0,
    username: (peer?['username'] ?? json['username']) as String?,
    phone: peer?['phone'] as String?,
    bio: (peer?['bio'] ?? json['description']) as String?,
    serverId: json['id'] as String,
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

PreviewMessage _message(VibicJson json) => PreviewMessage(
  _messageContent(json),
  _time(json['created_at']),
  outgoing: json['is_mine'] == true,
  serverId: json['id'] as String,
  serverSeq: json['seq'] as int,
);
