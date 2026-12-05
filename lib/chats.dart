import 'package:material_ui/material_ui.dart';

import 'conversation.dart';
import 'demo_chats.dart';
import 'theme.dart';

enum ChatFilter {
  all('Все'),
  personal('Личные'),
  communities('Сообщества');

  const ChatFilter(this.label);
  final String label;
}

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key});

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  ChatFilter _filter = ChatFilter.all;
  String _query = '';
  final _pins = <PreviewChat, List<int>>{};
  final _sent = <PreviewChat, List<PreviewMessage>>{};

  Iterable<PreviewChat> get _filteredChats {
    return demoChats.where((chat) {
      final matchesFilter = switch (_filter) {
        ChatFilter.all => true,
        ChatFilter.personal => chat.type == ChatType.personal,
        ChatFilter.communities => chat.type == ChatType.community,
      };
      return matchesFilter &&
          (chat.name.toLowerCase().contains(_query) ||
              (_sent[chat]?.last.preview ?? chat.preview)
                  .toLowerCase()
                  .contains(_query));
    });
  }

  void _openChat(PreviewChat chat, {bool replace = false}) {
    FocusManager.instance.primaryFocus?.unfocus();
    final route = MaterialPageRoute<void>(
      builder: (context) => ConversationScreen(
        chat: chat,
        sent: _sent[chat] ?? const [],
        pinnedIndices: _pins.putIfAbsent(chat, () => []),
        scrollToLatest: replace,
        onForward: (message) => _forward(chat, message),
        onSend: (message) {
          setState(() => _sent.putIfAbsent(chat, () => []).add(message));
        },
      ),
    );
    if (replace) {
      Navigator.of(context).pushReplacement(route);
    } else {
      Navigator.of(context).push(route);
    }
  }

  Future<void> _forward(PreviewChat source, PreviewMessage message) async {
    final destination = await Navigator.of(context).push<PreviewChat>(
      MaterialPageRoute(builder: (_) => _RecipientPicker(sent: _sent)),
    );
    if (!mounted || destination == null) return;
    final now = TimeOfDay.now();
    final forwarded = PreviewMessage(
      message.content,
      '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
      type: message.type,
      outgoing: true,
      forwardedFrom:
          message.forwardedFrom ?? (message.outgoing ? 'Вы' : source.name),
    );
    setState(() => _sent.putIfAbsent(destination, () => []).add(forwarded));
    _openChat(destination, replace: true);
  }

  Future<void> _pickChat() async {
    final chat = await showModalBottomSheet<PreviewChat>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final chat in demoChats)
              ListTile(
                leading: ChatAvatar(chat),
                title: Text(chat.name),
                onTap: () => Navigator.pop(context, chat),
              ),
          ],
        ),
      ),
    );
    if (mounted && chat != null) _openChat(chat);
  }

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final chats = _filteredChats.toList();
    return ScreenFrame(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Поиск чатов и людей',
                    hintStyle: TextStyle(
                      color: colors[VibicColor.secondaryText],
                    ),
                    prefixIcon: const Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: AssetIcon('search', 20),
                    ),
                    prefixIconConstraints: const BoxConstraints(minWidth: 42),
                    filled: true,
                    fillColor: colors[VibicColor.surface],
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    border: OutlineInputBorder(
                      borderSide: BorderSide.none,
                      borderRadius: BorderRadius.circular(22),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 13),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 10,
                    children: [
                      for (final filter in ChatFilter.values)
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: _filter == filter
                                ? colors[VibicColor.onSelected]
                                : colors[VibicColor.secondaryText],
                            backgroundColor: _filter == filter
                                ? colors[VibicColor.selectedFilter]
                                : Colors.transparent,
                            minimumSize: const Size(0, 34),
                            padding: const EdgeInsets.symmetric(horizontal: 11),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 15,
                              letterSpacing: 0,
                              fontWeight: _filter == filter
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                          onPressed: () => setState(() => _filter = filter),
                          child: Semantics(
                            selected: _filter == filter,
                            child: Text(filter.label),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: chats.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: Text(
                            'Чаты не найдены',
                            style: TextStyle(
                              color: colors[VibicColor.secondaryText],
                            ),
                          ),
                        ),
                      )
                    : ListView.builder(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.only(bottom: 145),
                        itemCount: chats.length,
                        itemBuilder: (context, index) {
                          final chat = chats[index];
                          final latest = _sent[chat]?.last;
                          return _ChatRow(
                            chat: chat,
                            preview: latest?.preview ?? chat.preview,
                            time: latest?.time ?? chat.time,
                            onTap: () => _openChat(chat),
                          );
                        },
                      ),
              ),
            ],
          ),
          if (MediaQuery.viewInsetsOf(context).bottom == 0) ...[
            const Positioned(
              bottom: 4,
              left: 0,
              right: 0,
              child: Center(child: _ChatNavigation()),
            ),
            Positioned(
              bottom: 81,
              right: 16,
              child: SizedBox.square(
                dimension: 54,
                child: FloatingActionButton(
                  onPressed: _pickChat,
                  tooltip: 'Выбрать чат',
                  backgroundColor: colors[VibicColor.composeAction],
                  elevation: 2,
                  shape: const CircleBorder(),
                  child: const AssetIcon('plus', 26),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({
    required this.chat,
    required this.preview,
    required this.time,
    required this.onTap,
  });

  final PreviewChat chat;
  final String preview;
  final String time;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 73),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              ChatAvatar(chat),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            chat.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: colors[VibicColor.text],
                            ),
                          ),
                        ),
                        if (chat.pinned) ...[
                          Semantics(
                            label: 'Закреплён',
                            child: const AssetIcon('pin', 12),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          time,
                          style: TextStyle(
                            color: colors[VibicColor.mutedText],
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors[VibicColor.secondaryText],
                              fontSize: 14,
                            ),
                          ),
                        ),
                        if (chat.unread > 0)
                          Semantics(
                            label: 'Непрочитанных: ${chat.unread}',
                            excludeSemantics: true,
                            child: Container(
                              constraints: const BoxConstraints(minWidth: 23),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: colors[VibicColor.unreadBadge],
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Text(
                                '${chat.unread}',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors[VibicColor.onSelected],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChatNavigation extends StatelessWidget {
  const _ChatNavigation();

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return Container(
      width: 260,
      padding: const EdgeInsets.symmetric(vertical: 9.5),
      decoration: BoxDecoration(
        color: colors[VibicColor.navigation],
        borderRadius: BorderRadius.circular(29),
        boxShadow: [
          BoxShadow(
            color: colors[VibicColor.navigationShadow],
            blurRadius: 7,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        children: [
          const _NavigationItem('Чаты', AssetIcon('chat', 23), selected: true),
          const _NavigationItem('Вайбы', AssetIcon('megaphone', 23)),
          _NavigationItem(
            'Профиль',
            CircleAvatar(
              radius: 13,
              backgroundColor: colors[VibicColor.profileAvatar],
              child: Text(
                'S',
                style: TextStyle(
                  color: colors[VibicColor.text],
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavigationItem extends StatelessWidget {
  const _NavigationItem(this.label, this.icon, {this.selected = false});

  final String label;
  final Widget icon;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return Expanded(
      child: Semantics(
        selected: selected,
        enabled: selected,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(height: 26, child: Center(child: icon)),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                color: selected
                    ? colors[VibicColor.accent]
                    : colors[VibicColor.secondaryText],
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecipientPicker extends StatefulWidget {
  const _RecipientPicker({required this.sent});
  final Map<PreviewChat, List<PreviewMessage>> sent;

  @override
  State<_RecipientPicker> createState() => _RecipientPickerState();
}

class _RecipientPickerState extends State<_RecipientPicker> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final matches = demoChats
        .where((c) => c.name.toLowerCase().contains(query))
        .toList();
    return ScreenFrame(
      child: Column(
        children: [
          AppBar(title: const Text('Переслать'), centerTitle: true),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onChanged: (value) =>
                  setState(() => query = value.trim().toLowerCase()),
              decoration: InputDecoration(
                hintText: 'Поиск по чатам',
                prefixIcon: const Icon(Icons.search),
                filled: true,
                fillColor: colors[VibicColor.surface],
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: matches.isEmpty
                ? const Center(child: Text('Чаты не найдены'))
                : ListView.builder(
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final chat = matches[index];
                      final latest = widget.sent[chat]?.last;
                      return _ChatRow(
                        chat: chat,
                        preview: latest?.preview ?? chat.preview,
                        time: latest?.time ?? chat.time,
                        onTap: () => Navigator.pop(context, chat),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
