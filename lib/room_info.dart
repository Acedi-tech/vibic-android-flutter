import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'account_ui.dart';
import 'composer_actions.dart';
import 'demo_chats.dart';
import 'demo_space.dart';
import 'photo_viewer.dart';
import 'prototype_tools.dart';
import 'theme.dart';

class RoomInfo extends StatefulWidget {
  const RoomInfo({
    required this.chat,
    required this.space,
    required this.muted,
    required this.onToggle,
    super.key,
  });
  final PreviewChat chat;
  final DemoSpace space;
  final bool muted;
  final VoidCallback onToggle;
  @override
  State<RoomInfo> createState() => _RoomInfoState();
}

const _roleLabel = {
  DemoRole.owner: 'Владелец',
  DemoRole.admin: 'Администратор',
  DemoRole.member: 'Участник',
};

class _RoomInfoState extends State<RoomInfo> {
  DemoRoom? get room => widget.space.rooms[widget.chat];
  late bool muted = widget.muted;
  late String tab = widget.chat.isChannel ? 'Медиа' : 'Участники';
  Future<bool> _confirm(String title, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(action, style: const TextStyle(color: accountDanger)),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _leave(DemoRoom group, bool delete) async {
    String? next;
    if (!delete && group.role == DemoRole.owner && group.members.isNotEmpty) {
      next = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(
                title: Text(
                  'Выбрать нового владельца',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              for (final name in group.members.keys)
                ListTile(
                  title: Text(name),
                  subtitle: Text(_roleLabel[group.members[name]]!),
                  onTap: () => Navigator.pop(c, name),
                ),
            ],
          ),
        ),
      );
      if (next == null || !mounted) return;
    }
    final destroy = delete || group.members.isEmpty;
    final title = destroy
        ? (group.source.isChannel
              ? 'Удалить вайб?'
              : delete
              ? 'Удалить группу?'
              : 'Вы последний участник. Удалить группу?')
        : next == null
        ? 'Покинуть сообщество?'
        : 'Передать владение участнику «$next» и выйти?';
    if (!await _confirm(title, destroy ? 'Удалить' : 'Покинуть') || !mounted)
      return;
    if (next != null) group.members[next] = DemoRole.owner;
    if (destroy) {
      for (final link in group.links) {
        link.revoked = true;
      }
    }
    group.role = DemoRole.member;
    widget.space.chats.remove(widget.chat);
    Navigator.pop(context, true);
  }

  Future<void> _member(DemoRoom group, String name) async {
    final role = group.members[name]!;
    final owner = group.role == DemoRole.owner;
    final manageable =
        owner || group.role == DemoRole.admin && role == DemoRole.member;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(name), subtitle: Text(_roleLabel[role]!)),
            if (owner)
              ListTile(
                title: Text(
                  role == DemoRole.admin
                      ? 'Снять права администратора'
                      : 'Назначить администратором',
                ),
                onTap: () => Navigator.pop(c, 'admin'),
              ),
            if (owner)
              ListTile(
                title: const Text('Передать владение'),
                onTap: () => Navigator.pop(c, 'transfer'),
              ),
            if (manageable)
              ListTile(
                title: const Text(
                  'Исключить из группы',
                  style: TextStyle(color: accountDanger),
                ),
                onTap: () => Navigator.pop(c, 'remove'),
              ),
            if (!manageable)
              ListTile(
                title: const Text('Скопировать имя'),
                onTap: () => Navigator.pop(c, 'copy'),
              ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: name));
      return;
    }
    if (action == 'transfer' &&
        !await _confirm('Передать владение участнику «$name»?', 'Передать'))
      return;
    if (action == 'remove' &&
        !await _confirm('Исключить участника «$name»?', 'Исключить'))
      return;
    if (!mounted) return;
    setState(() {
      if (action == 'admin')
        group.members[name] = role == DemoRole.admin
            ? DemoRole.member
            : DemoRole.admin;
      if (action == 'transfer') {
        group.role = DemoRole.admin;
        group.members[name] = DemoRole.owner;
      }
      if (action == 'remove') group.members.remove(name);
    });
  }

  Future<void> _action(String action) async {
    final group = room!;
    switch (action) {
      case 'edit':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => _RoomEdit(group)),
        );
      case 'links':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => _InviteLinks(group)),
        );
      case 'invite':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => _InvitePeople(group, widget.space),
          ),
        );
      case 'leave':
      case 'delete':
        await _leave(group, action == 'delete');
        return;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final group = room;
    final chat = group?.view ?? widget.chat;
    final colors = VibicPalette.of(context);
    final rank = demoChannels.indexOf(widget.chat);
    final tabs = [if (!chat.isChannel) 'Участники', 'Медиа', 'Файлы', 'Ссылки'];
    final messages = widget.space.history(widget.chat);
    final photos = messages.where((m) => m.type == MessageType.photo).toList();
    final links = messages
        .where((m) => m.invite != null || m.content.contains('https://'))
        .toList();
    final label = chat.isChannel
        ? (rank >= 0
              ? subscribers(rank)
              : chat.username == null
              ? 'Вайб'
              : '@${chat.username}')
        : 'Участников · ${(group?.members.length ?? 0) + 1}';
    return ScreenFrame(
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Назад',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back),
              ),
              const Spacer(),
              if (chat.username != null || group?.canInvite == true)
                IconButton(
                  tooltip: 'QR-код',
                  icon: const Icon(Icons.qr_code_rounded),
                  onPressed: () => showVibicCode(
                    context,
                    name: chat.name,
                    url: chat.username != null
                        ? 'https://vibic.app/${chat.username}'
                        : group!.link.url,
                    space: widget.space,
                  ),
                ),
              if (group != null)
                PopupMenuButton<String>(
                  tooltip: 'Управление',
                  onSelected: _action,
                  itemBuilder: (_) => [
                    if (!chat.isChannel && group.canInvite)
                      const PopupMenuItem(
                        value: 'invite',
                        child: Text('Пригласить участника'),
                      ),
                    if (group.canEdit)
                      PopupMenuItem(
                        value: 'edit',
                        child: Text(
                          chat.isChannel
                              ? 'Редактировать вайб'
                              : 'Редактировать группу',
                        ),
                      ),
                    if (group.canEdit && !chat.isChannel)
                      const PopupMenuItem(
                        value: 'links',
                        child: Text('Ссылки-приглашения'),
                      ),
                    if (!chat.isChannel)
                      const PopupMenuItem(
                        value: 'leave',
                        child: Text('Покинуть'),
                      ),
                    if (group.role == DemoRole.owner)
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(
                          chat.isChannel ? 'Удалить вайб' : 'Удалить группу',
                          style: const TextStyle(color: accountDanger),
                        ),
                      ),
                  ],
                ),
            ],
          ),
          Center(child: ChatAvatar(chat, size: 92)),
          const SizedBox(height: 12),
          Text(
            chat.name,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 24),
          ),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors[VibicColor.secondaryText]),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Чат'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () {
                    widget.onToggle();
                    setState(() => muted = !muted);
                  },
                  icon: Icon(
                    muted
                        ? Icons.notifications_off_outlined
                        : Icons.notifications_none,
                  ),
                  label: Text(muted ? 'Без звука' : 'Звук'),
                ),
              ),
            ],
          ),
          if (chat.username != null)
            ListTile(
              title: Text('@${chat.username}'),
              subtitle: const Text('Имя пользователя'),
              onTap: () async {
                await Clipboard.setData(
                  ClipboardData(text: '@${chat.username}'),
                );
                if (context.mounted) notice(context, 'Имя скопировано');
              },
            ),
          if (chat.bio?.isNotEmpty == true)
            ListTile(title: Text(chat.bio!), subtitle: const Text('Описание')),
          const SizedBox(height: 14),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              children: [
                for (final text in tabs)
                  TextButton(
                    onPressed: () => setState(() => tab = text),
                    style: TextButton.styleFrom(
                      foregroundColor:
                          colors[tab == text
                              ? VibicColor.accent
                              : VibicColor.secondaryText],
                    ),
                    child: Text(text),
                  ),
              ],
            ),
          ),
          if (tab == 'Участники' && group != null) ...[
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person_outline)),
              title: const Text('Вы'),
              subtitle: Text(_roleLabel[group.role]!),
            ),
            for (final name in group.members.keys)
              GestureDetector(
                onHorizontalDragEnd: (_) => _member(group, name),
                child: ListTile(
                  leading: CircleAvatar(child: Text(name.characters.first)),
                  title: Text(name),
                  subtitle: Text(_roleLabel[group.members[name]]!),
                  trailing: const Icon(Icons.more_horiz),
                  onTap: () => _member(group, name),
                ),
              ),
          ] else if (tab == 'Медиа' && photos.isNotEmpty)
            GridView.count(
              crossAxisCount: 3,
              crossAxisSpacing: 3,
              mainAxisSpacing: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final m in photos)
                  InkWell(
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PhotoViewer(
                          author: m.outgoing ? 'Вы' : chat.name,
                          localPath: m.mediaPath,
                          asset: m.mediaPath == null
                              ? 'assets/${m.fullImage ?? m.content}'
                              : null,
                          time: m.time,
                        ),
                      ),
                    ),
                    child: m.mediaPath == null
                        ? Image.asset('assets/${m.content}', fit: BoxFit.cover)
                        : Image.file(File(m.mediaPath!), fit: BoxFit.cover),
                  ),
              ],
            )
          else if (tab == 'Ссылки' && links.isNotEmpty)
            for (final m in links)
              ListTile(
                title: Text(m.invite ?? m.content),
                leading: const Icon(Icons.link),
                onTap: () async {
                  await Clipboard.setData(
                    ClipboardData(text: m.invite ?? m.content),
                  );
                  if (context.mounted) notice(context, 'Ссылка скопирована');
                },
              )
          else
            const Padding(
              padding: EdgeInsets.all(36),
              child: Center(child: Text('Здесь пока пусто')),
            ),
        ],
      ),
    );
  }
}

class _RoomEdit extends StatefulWidget {
  const _RoomEdit(this.room);
  final DemoRoom room;
  @override
  State<_RoomEdit> createState() => _RoomEditState();
}

class _RoomEditState extends State<_RoomEdit> {
  late final name = TextEditingController(text: widget.room.name);
  late final bio = TextEditingController(text: widget.room.description);
  late bool allow = widget.room.allowInvites;
  late Uint8List? avatar = widget.room.avatar;
  late bool removed = widget.room.photoRemoved;
  String? error;
  @override
  void dispose() {
    name.dispose();
    bio.dispose();
    super.dispose();
  }

  Future<void> _photo() async {
    if (avatar != null || widget.room.source.image != null && !removed) {
      final remove = await showModalBottomSheet<bool>(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('Изменить фото'),
                onTap: () => Navigator.pop(c, false),
              ),
              ListTile(
                title: const Text('Удалить фото'),
                onTap: () => Navigator.pop(c, true),
              ),
            ],
          ),
        ),
      );
      if (remove == null || !mounted) return;
      if (remove) {
        setState(() {
          avatar = null;
          removed = true;
        });
        return;
      }
    }
    final data = await chooseAvatar(context);
    if (data != null && mounted)
      setState(() {
        avatar = data;
        removed = false;
      });
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.room;
    return AccountPage(
      title: group.source.isChannel
          ? 'Редактировать вайб'
          : 'Редактировать группу',
      footer: FilledButton(
        onPressed: () {
          if (name.text.trim().isEmpty) {
            setState(() => error = 'Введите название');
            return;
          }
          group
            ..name = name.text.trim()
            ..description = bio.text.trim()
            ..avatar = avatar
            ..photoRemoved = removed
            ..allowInvites = allow;
          Navigator.pop(context);
        },
        child: const Text('Сохранить'),
      ),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: InkWell(
              onTap: _photo,
              child: Stack(
                alignment: Alignment.bottomRight,
                children: [
                  CircleAvatar(
                    radius: 46,
                    backgroundImage: avatar != null
                        ? MemoryImage(avatar!)
                        : !removed && group.source.image != null
                        ? AssetImage('assets/${group.source.image}')
                        : null,
                    child:
                        avatar == null &&
                            (removed || group.source.image == null)
                        ? Text(group.name.characters.first)
                        : null,
                  ),
                  const Icon(Icons.add_a_photo, semanticLabel: 'Изменить фото'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: name,
            maxLength: 128,
            decoration: InputDecoration(
              labelText: 'Название',
              errorText: error,
            ),
          ),
          TextField(
            controller: bio,
            maxLength: 255,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Описание'),
          ),
          if (!group.source.isChannel)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Приглашения от участников'),
              value: allow,
              onChanged: (v) => setState(() => allow = v),
            ),
        ],
      ),
    );
  }
}

class _InvitePeople extends StatefulWidget {
  const _InvitePeople(this.group, this.space);
  final DemoRoom group;
  final DemoSpace space;
  @override
  State<_InvitePeople> createState() => _InvitePeopleState();
}

class _InvitePeopleState extends State<_InvitePeople> {
  final chosen = <PreviewChat>{};
  String search = '';
  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final space = widget.space;
    final people = space.chats.where(
      (p) =>
          p.type == ChatType.personal &&
          !space.blocked.containsKey(p.peerId) &&
          !group.members.containsKey(p.name) &&
          p.name.toLowerCase().contains(search),
    );
    return AccountPage(
      title: 'Пригласить из чатов',
      footer: FilledButton(
        onPressed: chosen.isEmpty
            ? null
            : () {
                final link = group.link;
                for (final person in chosen) {
                  space
                      .history(person)
                      .add(
                        PreviewMessage(
                          group.name,
                          localTime(),
                          outgoing: true,
                          invite: link.url,
                        ),
                      );
                }
                Navigator.pop(context);
                notice(context, 'Приглашения добавлены в демочаты');
              },
        child: const Text('Отправить приглашения'),
      ),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            onChanged: (v) => setState(() => search = v.trim().toLowerCase()),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Поиск по чатам',
            ),
          ),
          if (people.isEmpty) const ListTile(title: Text('Чаты не найдены')),
          for (final person in people)
            Builder(
              builder: (context) {
                final pending = space
                    .history(person)
                    .any(
                      (m) =>
                          m.invite != null &&
                          group.links.any(
                            (link) => link.valid && link.url == m.invite,
                          ),
                    );
                return CheckboxListTile(
                  secondary: ChatAvatar(person, size: 40),
                  title: Text(person.name),
                  subtitle: pending ? const Text('Ожидание') : null,
                  value: chosen.contains(person),
                  onChanged: pending
                      ? null
                      : (v) => setState(() {
                          if (v == true) {
                            chosen.add(person);
                          } else {
                            chosen.remove(person);
                          }
                        }),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _InviteLinks extends StatefulWidget {
  const _InviteLinks(this.room);
  final DemoRoom room;
  @override
  State<_InviteLinks> createState() => _InviteLinksState();
}

class _InviteLinksState extends State<_InviteLinks> {
  @override
  Widget build(BuildContext context) => AccountPage(
    title: 'Ссылки-приглашения',
    child: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Ссылки действуют только в этом демосеансе. Срок действия — 7 дней.',
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => setState(widget.room.createLink),
          icon: const Icon(Icons.add),
          label: const Text('Создать ссылку'),
        ),
        for (final link in widget.room.links)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(link.url),
                  const SizedBox(height: 8),
                  Text(
                    link.valid
                        ? 'Использований · ${link.uses}   До ${link.expires.day}.${link.expires.month}'
                        : link.revoked
                        ? 'Отозвана'
                        : 'Срок истёк',
                  ),
                  if (link.valid)
                    Wrap(
                      children: [
                        TextButton(
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: link.url),
                            );
                            if (context.mounted)
                              notice(context, 'Ссылка скопирована');
                          },
                          child: const Text('Копировать'),
                        ),
                        TextButton(
                          onPressed: () => setState(() => link.revoked = true),
                          child: const Text('Отозвать'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

class InviteCard extends StatelessWidget {
  const InviteCard({
    required this.space,
    required this.message,
    required this.refresh,
    required this.open,
    super.key,
  });
  final DemoSpace space;
  final PreviewMessage message;
  final VoidCallback refresh;
  final ValueChanged<PreviewChat> open;
  @override
  Widget build(BuildContext context) {
    final link = space.lookup(message.invite!);
    final group = link?.room;
    final joined = group != null && space.chats.contains(group.source);
    return Align(
      alignment: message.outgoing
          ? Alignment.centerRight
          : Alignment.centerLeft,
      child: Container(
        width: 264,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: VibicPalette.of(context)[VibicColor.surface],
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Приглашение в сообщество',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 10),
            Text(
              group?.name ?? message.content,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
            ),
            if (link == null || !link.valid)
              const Text('Ссылка недействительна')
            else ...[
              Text(
                'Участников · ${group!.members.length + (joined ? 1 : 0)}   До ${link.expires.day}.${link.expires.month}',
                style: const TextStyle(fontSize: 12),
              ),
              if (joined)
                TextButton(
                  onPressed: () => open(group.source),
                  child: const Text('Открыть'),
                )
              else if (space.declined.contains(link.url))
                const Text('Приглашение отклонено')
              else
                Wrap(
                  children: [
                    FilledButton(
                      onPressed: () {
                        if (space.join(link)) open(group.source);
                      },
                      child: const Text('Вступить'),
                    ),
                    TextButton(
                      onPressed: () {
                        space.declined.add(link.url);
                        refresh();
                      },
                      child: const Text('Отказаться'),
                    ),
                  ],
                ),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: Text(message.time, style: const TextStyle(fontSize: 11)),
            ),
          ],
        ),
      ),
    );
  }
}
