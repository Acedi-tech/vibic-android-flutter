import 'dart:typed_data';

import 'package:flutter/painting.dart';

enum ChatType { personal, community }

enum MessageType { text, photo, voice, videoNote, video }

class PreviewContactPreferences {
  bool added = false;
  bool muted = false;
}

class PreviewChat {
  const PreviewChat({
    required this.name,
    required this.preview,
    required this.time,
    this.type = ChatType.personal,
    this.isChannel = false,
    this.localMembers,
    this.isGuest = false,
    this.restriction,
    this.image,
    this.initials,
    this.avatarColor = const Color(0xff4755a0),
    this.initialsColor = const Color(0xfff9f7fa),
    this.unread = 0,
    this.pinned = false,
    this.online = false,
    this.username,
    this.phone,
    this.bio,
    this.messages = const [],
    this.serverId,
    this.peerId,
    this.avatarId,
    this.localAvatar,
    this.allowInvites = true,
    this.lastSeen,
    this.lastReadSeq,
    this.readByOthers = 0,
    this.lastEventSeq,
    this.clearedSeq = 0,
    this.muted = false,
    this.canSend = true,
  });

  final String name;
  final String preview;
  final String time;
  final ChatType type;
  final bool isChannel;
  final List<String>? localMembers;
  final bool isGuest;
  final String? restriction;
  final String? image;
  final String? initials;
  final Color avatarColor;
  final Color initialsColor;
  final int unread;
  final bool pinned;
  final bool online;
  final String? username;
  final String? phone;
  final String? bio;
  final List<PreviewMessage> messages;
  final String? serverId;
  final String? peerId;
  final String? avatarId;
  final Uint8List? localAvatar;
  final bool allowInvites;
  final DateTime? lastSeen;
  final int? lastReadSeq;
  final int readByOthers;
  final int? lastEventSeq;
  final int clearedSeq;
  final bool muted;
  final bool canSend;
}

class PreviewMessage {
  const PreviewMessage(
    this.content,
    this.time, {
    this.type = MessageType.text,
    this.outgoing = false,
    this.read = false,
    this.bubbleWidth,
    this.forwardedFrom,
    this.fullImage,
    this.canForward = true,
    this.mediaPath,
    this.waveform = const [],
    this.serverId,
    this.serverSeq,
    this.serverEventSeq,
    this.createdAt,
    this.mediaId,
    this.thumbnailId,
    this.duration,
    this.reply,
    this.invite,
    this.edited = false,
  });

  final String content;
  final String time;
  final MessageType type;
  final bool outgoing;
  final bool read;
  final double? bubbleWidth;
  final String? forwardedFrom;
  final String? fullImage;
  final bool canForward;
  final String? mediaPath;
  final List<double> waveform;
  final String? serverId;
  final int? serverSeq;
  final int? serverEventSeq;
  final DateTime? createdAt;
  final String? mediaId;
  final String? thumbnailId;
  final Duration? duration;
  final String? reply;
  final String? invite;
  final bool edited;

  String get preview => switch (type) {
    MessageType.text => content,
    MessageType.photo => 'Фотография',
    MessageType.video => 'Видео',
    MessageType.voice => 'Голосовое сообщение',
    MessageType.videoNote => 'Видеосообщение',
  };
}

const demoChats = [
  PreviewChat(
    name: 'Анна Петрова',
    peerId: 'demo-0',
    preview: 'Встретимся у входа в семь?',
    time: '14:32',
    image: 'anna.png',
    unread: 2,
    pinned: true,
    online: true,
    username: 'anna_petrova',
    phone: '+7 (999) 123-45-67',
    bio: 'Горы, плёночная камера и прогулки.',
    messages: [
      PreviewMessage(
        'Нашла классный маршрут на выходные. Посмотри!',
        '14:21',
        bubbleWidth: 232,
      ),
      PreviewMessage(
        'mountains.png',
        '14:21',
        type: MessageType.photo,
        fullImage: 'profile-photo-1.png',
      ),
      PreviewMessage(
        'Какие виды! Давай возьмём камеру и останемся до заката.',
        '14:25',
        outgoing: true,
        read: true,
        bubbleWidth: 270,
      ),
      PreviewMessage('0:18', '14:30', type: MessageType.voice),
      PreviewMessage('Встретимся у входа в семь?', '14:32', bubbleWidth: 257),
    ],
  ),
  PreviewChat(
    name: 'Команда студии',
    preview: 'Миша: Макеты уже в папке',
    time: '13:15',
    initials: 'Ко',
    unread: 5,
    pinned: true,
    type: ChatType.community,
  ),
  PreviewChat(
    name: 'Дмитрий',
    peerId: 'demo-1',
    preview: 'Голосовое сообщение',
    time: '12:45',
    image: 'dmitry.png',
    messages: [PreviewMessage('0:18', '12:45', type: MessageType.voice)],
  ),
  PreviewChat(
    name: 'Планы на выходные',
    preview: 'Ира: Как вам этот маршрут?',
    time: '11:20',
    image: 'mountainavatar.png',
    unread: 3,
    type: ChatType.community,
  ),
  PreviewChat(
    name: 'Елена',
    peerId: 'demo-2',
    preview: 'Отправила фотографии',
    time: '10:08',
    image: 'elena.png',
  ),
  PreviewChat(
    name: 'Редакция',
    isChannel: true,
    username: 'editorial',
    messages: [PreviewMessage('Беру текст в работу', '09:42')],
    preview: 'Лёша: Беру текст в работу',
    time: '09:42',
    initials: 'п.',
    avatarColor: Color(0xffcbbab0),
    initialsColor: Color(0xff342b24),
    type: ChatType.community,
  ),
  PreviewChat(
    name: 'Алексей',
    peerId: 'demo-3',
    preview: 'Спасибо за подборку!',
    time: 'Вчера',
    image: 'alex.png',
  ),
];
