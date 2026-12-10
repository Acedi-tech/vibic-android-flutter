import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'chat_api.dart';
import 'conversation.dart';
import 'demo_chats.dart';
import 'new_chat.dart';
import 'theme.dart';
import 'vibic_api.dart';

enum ChatFilter {
  all('Все'),
  personal('Личные'),
  communities('Сообщества');

  const ChatFilter(this.label);
  final String label;
}

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({this.api, super.key});

  final VibicApi? api;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  ChatFilter _filter = ChatFilter.all;
  String _query = '';
  late final _server = widget.api == null ? null : ChatApi(widget.api!);
  late List<PreviewChat> _chats = _server == null ? [...demoChats] : [];
  bool _loadingChats = false;
  String? _loadError;
  bool _signingOut = false;
  final _pins = <PreviewChat, List<int>>{};
  final _sent = <PreviewChat, List<PreviewMessage>>{};
  final _contacts = <PreviewChat, PreviewContactPreferences>{};

  @override
  void initState() {
    super.initState();
    if (_server != null) _loadChats();
  }

  Future<void> _loadChats() async {
    if (_loadingChats) return;
    setState(() {
      _loadingChats = true;
      _loadError = null;
    });
    try {
      final chats = await _server!.list();
      if (!mounted) return;
      setState(() {
        _chats = chats;
        _sent.clear();
      });
    } on VibicProblem catch (error) {
      if (mounted) setState(() => _loadError = error.message);
    } finally {
      if (mounted) setState(() => _loadingChats = false);
    }
  }

  void _showError(VibicProblem problem) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(problem.message)));
    }
  }

  Future<void> _account() async {
    if (_signingOut) return;
    final signOut = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выйти из аккаунта?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (!mounted || signOut != true) return;
    _signingOut = true;
    try {
      await widget.api!.signOut();
    } on VibicProblem catch (error) {
      _showError(error);
    } finally {
      _signingOut = false;
    }
  }

  Iterable<PreviewChat> get _filteredChats {
    return _chats.where((chat) {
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

  Future<void> _openChat(PreviewChat chat, {bool replace = false}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final route = MaterialPageRoute<void>(
      builder: (context) => ConversationScreen(
        chat: chat,
        api: _server,
        sent: _server == null ? _sent[chat] ?? const [] : const [],
        pinnedIndices: _server == null ? _pins.putIfAbsent(chat, () => []) : [],
        contactPreferences: _server == null
            ? _contacts.putIfAbsent(chat, PreviewContactPreferences.new)
            : null,
        onForward: (message) => _forward(chat, message),
        onSend: (message) {
          if (!mounted || _server != null) return;
          setState(() {
            if (!_chats.contains(chat)) _chats.add(chat);
            _sent.putIfAbsent(chat, () => []).add(message);
          });
        },
      ),
    );
    if (replace) {
      await Navigator.of(context).pushReplacement(route);
    } else {
      await Navigator.of(context).push(route);
    }
    if (mounted && _server != null) await _loadChats();
  }

  Future<void> _forward(PreviewChat source, PreviewMessage message) async {
    final destination = await Navigator.of(context).push<PreviewChat>(
      MaterialPageRoute(
        builder: (_) => _RecipientPicker(
          chats: _chats.where((chat) => chat.canSend).toList(),
          sent: _sent,
        ),
      ),
    );
    if (!mounted || destination == null) return;
    final server = _server;
    if (server != null) {
      await _forwardOnServer(server, destination, message);
      return;
    }
    final now = TimeOfDay.now();
    final forwarded = PreviewMessage(
      message.content,
      '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
      type: message.type,
      fullImage: message.fullImage,
      mediaPath: message.mediaPath,
      waveform: message.waveform,
      outgoing: true,
      forwardedFrom:
          message.forwardedFrom ?? (message.outgoing ? 'Вы' : source.name),
    );
    setState(() => _sent.putIfAbsent(destination, () => []).add(forwarded));
    _openChat(destination, replace: true);
  }

  Future<void> _forwardOnServer(
    ChatApi server,
    PreviewChat destination,
    PreviewMessage message,
  ) async {
    final requestId = const Uuid().v4();
    Future<void> forward() async {
      try {
        await server.send(destination.serverId!, requestId, {
          'forward_from_message_id': message.serverId!,
        });
        if (mounted) _openChat(destination);
      } on VibicProblem catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.message),
            action: SnackBarAction(label: 'Повторить', onPressed: forward),
          ),
        );
      }
    }

    await forward();
  }

  Future<void> _pickChat() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final server = _server;
    final chat = await Navigator.of(context).push<PreviewChat>(
      MaterialPageRoute(
        builder: (_) => server == null
            ? const NewChatScreen()
            : ServerNewChatScreen(api: server),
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
                    hintText: _server == null
                        ? 'Поиск чатов и людей'
                        : 'Поиск чатов',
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
                child: _server != null
                    ? _serverList(chats)
                    : chats.isEmpty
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
            Positioned(
              bottom: 4,
              left: 0,
              right: 0,
              child: Center(
                child: _ChatNavigation(
                  onAccount: _server == null ? null : _account,
                ),
              ),
            ),
            Positioned(
              bottom: 81,
              right: 16,
              child: SizedBox.square(
                dimension: 54,
                child: FloatingActionButton(
                  onPressed: _pickChat,
                  tooltip: 'Новый чат',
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

  Widget _serverList(List<PreviewChat> chats) {
    if (_loadingChats && _chats.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _loadError;
    return RefreshIndicator(
      onRefresh: _loadChats,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 145),
        children: [
          if (error != null)
            ListTile(
              title: Text(error),
              trailing: TextButton(
                onPressed: _loadChats,
                child: const Text('Повторить'),
              ),
            ),
          if (error == null && chats.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: Text('Чаты не найдены')),
            ),
          for (final chat in chats)
            _ChatRow(
              chat: chat,
              preview: chat.preview,
              time: chat.time,
              onTap: () => _openChat(chat),
            ),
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
  const _ChatNavigation({this.onAccount});

  final VoidCallback? onAccount;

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
            onTap: onAccount,
          ),
        ],
      ),
    );
  }
}

class _NavigationItem extends StatelessWidget {
  const _NavigationItem(
    this.label,
    this.icon, {
    this.selected = false,
    this.onTap,
  });

  final String label;
  final Widget icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return Expanded(
      child: Semantics(
        selected: selected,
        enabled: selected || onTap != null,
        child: InkWell(
          onTap: onTap,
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
      ),
    );
  }
}

class _RecipientPicker extends StatefulWidget {
  const _RecipientPicker({required this.chats, required this.sent});
  final List<PreviewChat> chats;
  final Map<PreviewChat, List<PreviewMessage>> sent;

  @override
  State<_RecipientPicker> createState() => _RecipientPickerState();
}

class _RecipientPickerState extends State<_RecipientPicker> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final matches = widget.chats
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
