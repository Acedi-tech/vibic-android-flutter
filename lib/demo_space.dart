import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'demo_chats.dart';

/// Session-only data. Nothing from this model goes to a Vibic endpoint.
abstract interface class DemoAccount {
  DemoSpace get space;
}

const trends = [
  (
    'Дизайн каждый день',
    'design_daily',
    'D.',
    'Цветовые пары в городской среде',
    '84,2',
    '1 842',
  ),
  (
    'Типографика',
    'type_daily',
    'Aa',
    'Новый шрифт для длинных текстов',
    '46,3',
    '1 420',
  ),
  (
    'Тихие места',
    'quiet_places',
    'Т',
    'Маршрут через сосновый лес',
    '32,5',
    '986',
  ),
  (
    'На слух',
    'listen_today',
    '≈',
    'Пластинки для дождливого утра',
    '20,8',
    '804',
  ),
  ('Бумага', 'paper_club', 'п.', 'Как собирают печатный журнал', '18,6', '716'),
  (
    'Северный берег',
    'north_shore',
    'С',
    'Первые заморозки у воды',
    '12,1',
    '532',
  ),
  ('Vibic', 'vibic', 'v.', 'Что нового в приложении', '9,4', '480'),
];

String subscribers(int rank) {
  final number = trends[rank].$5.split(',');
  return '${number.first} ${number.last}00 подписчиков';
}

const _channelColors = [
  Color(0xff6542b2),
  Color(0xff353444),
  Color(0xff326b61),
  Color(0xff994567),
  Color(0xff8e593b),
  Color(0xff315f82),
  Color(0xff823dc3),
];

final demoChannels = [
  for (final (rank, t) in trends.indexed)
    PreviewChat(
      name: t.$1,
      username: t.$2,
      initials: t.$3,
      avatarColor: _channelColors[rank],
      preview: t.$4,
      bio: t.$4,
      time: '12:42',
      type: ChatType.community,
      isChannel: true,
      canSend: false,
      messages: t == trends.first
          ? const [
              PreviewMessage(
                'Город в трёх цветах\nСиний в тенях, терракота на фасадах и тёплый свет вывесок. Три оттенка одной вечерней прогулки.',
                '12:40',
              ),
              PreviewMessage(
                'Буквы на фасадах\nВ субботу ищем вывески ручной работы. Присмотритесь к засечкам и следам кисти на эмали.',
                '12:42',
              ),
            ]
          : [PreviewMessage(t.$4, '12:42')],
    ),
];

enum DemoRole { owner, admin, member }

class DemoRoom {
  DemoRoom(this.source, this.role, this.members)
    : name = source.name,
      description = source.bio ?? '',
      avatar = source.localAvatar,
      allowInvites = source.allowInvites;
  final PreviewChat source;
  String name, description;
  Uint8List? avatar;
  bool photoRemoved = false;
  bool allowInvites;
  DemoRole role;
  final Map<String, DemoRole> members;
  bool get canEdit => role != DemoRole.member;
  bool get canInvite => canEdit || allowInvites;
  final links = <DemoInvite>[];
  DemoInvite createLink() {
    final link = DemoInvite(this);
    links.insert(0, link);
    return link;
  }

  DemoInvite get link =>
      links.where((l) => l.valid).firstOrNull ?? createLink();

  PreviewChat get view => PreviewChat(
    name: name,
    preview: source.preview,
    time: source.time,
    type: ChatType.community,
    isChannel: source.isChannel,
    username: source.username,
    initials: name == source.name
        ? source.initials
        : name.characters.first.toUpperCase(),
    image: photoRemoved ? null : source.image,
    localAvatar: avatar,
    bio: description,
    pinned: source.pinned,
    unread: source.unread,
    canSend: source.canSend,
    localMembers: source.isChannel ? null : members.keys.toList(),
  );
}

class DemoInvite {
  DemoInvite(this.room);
  final DemoRoom room;
  final url = 'https://vibic.app/join/${const Uuid().v4()}';
  final expires = DateTime.now().add(const Duration(days: 7));
  int uses = 0;
  bool revoked = false;
  bool get valid => !revoked && DateTime.now().isBefore(expires);
}

class DemoSpace {
  final blocked = <String, PreviewChat>{};
  final chats = [...demoChats];
  final rooms = <PreviewChat, DemoRoom>{};
  final histories = <PreviewChat, List<PreviewMessage>>{};
  final reports = <PreviewMessage>{};
  final declined = <String>{};
  final read = <PreviewChat>{};
  final drafts = <PreviewChat, String>{};
  int? rating;

  void Function(String)? openLink;

  static const peerNames = {
    'demo-0': 'Анна Петрова',
    'demo-1': 'Дмитрий',
    'demo-2': 'Елена',
    'demo-3': 'Алексей',
    'demo-maria': 'Мария',
  };
  DemoSpace() {
    rooms[demoChats[1]] = DemoRoom(demoChats[1], DemoRole.owner, {
      'Анна Петрова': DemoRole.member,
      'Михаил Волков': DemoRole.admin,
      'Дмитрий': DemoRole.member,
    });
    rooms[demoChats[3]] = DemoRoom(demoChats[3], DemoRole.admin, {
      'Анна Петрова': DemoRole.owner,
      'Елена': DemoRole.member,
    });
    final club = const PreviewChat(
      name: 'Прогулки по городу',
      preview: '',
      time: '',
      initials: 'ПГ',
      type: ChatType.community,
      bio: 'Встречаемся на выходных',
    );
    final room = rooms[club] = DemoRoom(club, DemoRole.member, {
      'Анна Петрова': DemoRole.owner,
      'Михаил Волков': DemoRole.admin,
    });
    history(demoChats[4])
        .add(PreviewMessage(club.name, '10:09', invite: room.link.url));
  }

  List<PreviewMessage> history(PreviewChat chat) => histories.putIfAbsent(
    chat,
    () => [
      if (chat.messages.isEmpty && chat.preview.isNotEmpty)
        PreviewMessage(chat.preview, chat.time),
      ...chat.messages,
    ],
  );

  void addRoom(PreviewChat chat) {
    rooms[chat] = DemoRoom(chat, DemoRole.owner, {
      for (final id in chat.localMembers ?? <String>[])
        peerNames[id] ?? id: DemoRole.member,
    });
    chats.insert(0, chat);
  }

  DemoInvite? lookup(String url) => rooms.values
      .expand((r) => r.links)
      .where((i) => i.url == url)
      .firstOrNull;

  bool join(DemoInvite link) {
    if (!link.valid || chats.contains(link.room.source)) return false;
    chats.insert(0, link.room.source);
    declined.remove(link.url);
    link.uses++;
    return true;
  }
}
