import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'account_profile.dart';
import 'chat_api.dart';
import 'chat_realtime.dart';
import 'chat_list_state.dart';
import 'conversation.dart';
import 'demo_chats.dart';
import 'firebase_push_device.dart';
import 'new_chat.dart';
import 'phone_contacts.dart';
import 'push_session.dart';
import 'theme.dart';
import 'vibic_api.dart';

enum ChatFilter {
  all('Все', 49),
  personal('Личные', 79),
  communities('Сообщества', 116);

  const ChatFilter(this.label, this.width);
  final String label;
  final double width;
}

enum _HomeTab { chats, vibes, profile }

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({this.api, this.user, this.onProfileChanged, super.key});

  final VibicApi? api;
  final VibicJson? user;
  final ValueChanged<VibicJson>? onProfileChanged;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  ChatFilter _filter = ChatFilter.all;
  _HomeTab _tab = _HomeTab.chats;
  bool get _showVibes => _tab == _HomeTab.vibes;
  final _search = TextEditingController();
  String _query = '';
  Timer? _channelDebounce;
  int _channelRequest = 0;
  bool _findingChannels = false;
  bool _openingChannel = false;
  VibicProblem? _channelError;
  List<PreviewChat> _channels = const [];
  bool get _publicSearch =>
      _showVibes && _server != null && _query.runes.length >= 3;
  late final _server = widget.api == null ? null : ChatApi(widget.api!);
  late final _phoneBook = _server == null ? null : PhoneBook();
  bool _openingContact = false;
  late List<PreviewChat> _chats = _server == null ? [...demoChats] : [];
  bool _loadingChats = false;
  bool _reloadAfterRequest = false;
  int _membershipRevision = 0;
  AppLifecycleListener? _socketLifecycle;
  StreamSubscription<RealtimeNotice>? _chatEvents;
  PushSession? _push;
  int _notificationRequest = 0;
  Timer? _chatRefresh;
  VibicProblem? _loadError;
  final _pins = <PreviewChat, List<int>>{};
  final _sent = <PreviewChat, List<PreviewMessage>>{};
  final _contacts = <PreviewChat, PreviewContactPreferences>{};

  @override
  void initState() {
    super.initState();
    if (_server case final server?) {
      if (server.realtime case final realtime?) {
        _chatEvents = realtime.events.listen(_onRealtime);
        realtime.start();
      }
      final phoneBook = _phoneBook!;
      phoneBook.addListener(_onContactsChanged);
      if (server.api.secureTransport) {
        _push = PushSession(
          server.api,
          FirebasePushDevice(),
          onOpen: _openNotification,
          onSync: () {
            if (server.realtime != null) {
              server.realtime!.refreshFromPush();
            } else {
              _scheduleChatRefresh();
            }
          },
        );
        unawaited(_push!.start());
      }
      _socketLifecycle = AppLifecycleListener(
        onResume: () {
          server.realtime?.start();
          unawaited(_push?.refresh());
          unawaited(phoneBook.refresh());
        },
        onHide: server.realtime?.stop,
        onPause: server.realtime?.stop,
        onDetach: server.realtime?.stop,
      );
      unawaited(phoneBook.refresh());
      _loadChats();
    }
  }

  @override
  void dispose() {
    _push?.dispose();
    _chatRefresh?.cancel();
    unawaited(_chatEvents?.cancel());
    _socketLifecycle?.dispose();
    _server?.realtime?.dispose();
    _phoneBook?.dispose();
    _channelDebounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onContactsChanged() {
    if (_tab == _HomeTab.chats && _query.isNotEmpty) setState(() {});
  }

  void _onRealtime(RealtimeNotice notice) {
    if (notice is RealtimeFrame) _server?.observe(notice);
    if (notice is RealtimeFrame &&
        (notice.type == 'chat.removed' ||
            (notice.type == 'chat.updated' &&
                notice.payload.containsKey('my_role')))) {
      _membershipRevision++;
    }
    final reload = switch (notice) {
      RefreshedChats() => false,
      RealtimeSync(:final refreshChats) => refreshChats,
      RealtimeFrame(:final type) => switch (type) {
        'read' ||
        'message.new' ||
        'message.edited' ||
        'message.deleted' ||
        'chat.updated' ||
        'chat.removed' => true,
        _ => false,
      },
    };
    if (reload) _scheduleChatRefresh();
  }

  void _scheduleChatRefresh() {
    _chatRefresh ??= Timer(const Duration(milliseconds: 400), () {
      _chatRefresh = null;
      if (_loadingChats) {
        _reloadAfterRequest = true;
      } else {
        unawaited(_loadChats());
      }
    });
  }

  void _resetChannels() {
    _channelDebounce?.cancel();
    _channelRequest++;
    _openingChannel = false;
    _findingChannels = false;
    _channelError = null;
    _channels = const [];
  }

  void _onQuery(String value) {
    final trimmed = value.trim();
    if (_query == trimmed.toLowerCase()) return;
    setState(() {
      _resetChannels();
      _query = trimmed.toLowerCase();
      if (_publicSearch) {
        _findingChannels = true;
        _channelDebounce = Timer(
          const Duration(milliseconds: 350),
          _findChannels,
        );
      }
    });
  }

  Future<void> _findChannels() async {
    if (!mounted || !_publicSearch) return;
    _channelDebounce?.cancel();
    final request = ++_channelRequest;
    setState(() {
      _channelError = null;
      _openingChannel = false;
      _findingChannels = true;
    });
    try {
      final result = await _server!.searchChannels(_search.text);
      if (mounted && request == _channelRequest)
        setState(() => _channels = result);
    } on VibicProblem catch (error) {
      if (mounted && request == _channelRequest)
        setState(() => _channelError = error);
    } finally {
      if (mounted && request == _channelRequest)
        setState(() => _findingChannels = false);
    }
  }

  Future<void> _openChannel(PreviewChat item) async {
    if (_openingChannel || _findingChannels) return;
    final request = ++_channelRequest;
    final revision = _membershipRevision;
    setState(() => _openingChannel = true);
    try {
      final channel = await _server!.openChannel(item.serverId!);
      if (!mounted ||
          request != _channelRequest ||
          ModalRoute.isCurrentOf(context) != true)
        return;
      if (revision != _membershipRevision ||
          channel.username?.toLowerCase() != item.username?.toLowerCase()) {
        await _findChannels();
        return;
      }
      unawaited(_openChat(channel));
    } on VibicProblem catch (error) {
      if (!mounted || request != _channelRequest) return;
      if (error.status == 404 || error.status == 403) {
        setState(
          () => _channels = _channels
              .where((chat) => chat.serverId != item.serverId)
              .toList(),
        );
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (mounted && request == _channelRequest)
        setState(() => _openingChannel = false);
    }
  }

  void _selectTab(_HomeTab tab) {
    _resetChannels();
    FocusManager.instance.primaryFocus?.unfocus();
    _search.clear();
    setState(() {
      _tab = tab;
      _query = '';
    });
  }

  Future<void> _loadChats() async {
    if (_loadingChats) return;
    setState(() {
      _loadingChats = true;
      _loadError = null;
    });
    try {
      final revision = _membershipRevision;
      final chats = await _server!.list();
      if (!mounted) return;
      // Do not let an earlier list request restore permissions revoked over WS.
      if (revision != _membershipRevision) {
        _reloadAfterRequest = true;
        return;
      }
      setState(() {
        _chats = chats;
        _sent.clear();
      });
      unawaited(_server.reconcileCache(chats));
      _server.realtime?.listRefreshed(chats);
    } on VibicProblem catch (error) {
      if (mounted) setState(() => _loadError = error);
    } finally {
      if (mounted) {
        setState(() => _loadingChats = false);
        if (_reloadAfterRequest) {
          _reloadAfterRequest = false;
          _scheduleChatRefresh();
        }
      }
    }
  }

  Iterable<PreviewChat> get _filteredChats {
    if (_publicSearch) return _channels;
    return _chats.where((chat) {
      if (_showVibes && !chat.isChannel) return false;
      final matchesFilter = switch (_filter) {
        ChatFilter.all => true,
        ChatFilter.personal => chat.type == ChatType.personal,
        ChatFilter.communities => chat.type == ChatType.community,
      };
      return (_showVibes || matchesFilter) &&
          (chat.name.toLowerCase().contains(_query) ||
              (_showVibes && '@${chat.username ?? ''}'.contains(_query)) ||
              (_sent[chat]?.last.preview ?? chat.preview)
                  .toLowerCase()
                  .contains(_query));
    });
  }

  Future<void> _openNotification(String chatId) async {
    final request = ++_notificationRequest;
    try {
      final chat = await _server!.resolveNotification(chatId);
      if (!mounted ||
          request != _notificationRequest ||
          widget.api!.sessionExpired.value)
        return;
      _selectTab(_HomeTab.chats);
      Navigator.of(context).popUntil((route) => route.isFirst);
      unawaited(_openChat(chat));
    } on VibicProblem catch (error) {
      if (!mounted ||
          request != _notificationRequest ||
          widget.api!.sessionExpired.value)
        return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    }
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
    if (!message.canForward) return;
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
    final session = server.api.activeSession;
    Future<void> forward() async {
      if (!mounted || session == null || session != server.api.activeSession)
        return;
      try {
        // The recipient picker or a retry may outlive the right to send.
        final current = await server.getChat(destination.serverId!);
        if (!mounted || session != server.api.activeSession) return;
        if (!current.canSend ||
            current.peerId != destination.peerId ||
            current.type != destination.type ||
            current.isChannel != destination.isChannel) {
          throw const VibicProblem('Отправка сообщений в этот чат недоступна.');
        }
        await server.send(destination.serverId!, requestId, {
          'forward_from_message_id': message.serverId!,
        });
        if (mounted && session == server.api.activeSession) _openChat(current);
      } on VibicProblem catch (error) {
        if (!mounted || session != server.api.activeSession) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.message),
            action: error.connectionFailed || (error.status ?? 0) >= 500
                ? SnackBarAction(label: 'Повторить', onPressed: forward)
                : null,
          ),
        );
      }
    }

    await forward();
  }

  Future<void> _pickChat({String query = ''}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final server = _server;
    final chat = await Navigator.of(context).push<PreviewChat>(
      MaterialPageRoute(
        builder: (_) => NewChatScreen(
          api: server,
          phoneBook: _phoneBook,
          people: _chats
              .where((chat) => chat.type == ChatType.personal)
              .toList(),
          initialQuery: query,
        ),
      ),
    );
    if (mounted && chat != null) _openChat(chat);
  }

  Future<void> _openContact(PhoneContact contact) async {
    if (_openingContact) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final phone = await pickContactNumber(context, contact);
    if (!mounted || phone == null || _openingContact) return;
    setState(() => _openingContact = true);
    try {
      final chat = await _server!.openByPhone(phone);
      if (mounted) unawaited(_openChat(chat));
    } on VibicProblem catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _openingContact = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final chats = _filteredChats.toList();
    final showProfile = _tab == _HomeTab.profile;
    final user = widget.user;
    // Only the floating controls need to avoid system gestures. Let the
    // scrollable paint through the area on either side of the pill.
    final safeBottom = math.max(24.0, MediaQuery.paddingOf(context).bottom);
    final labelExtra =
        math.max(0.0, MediaQuery.textScalerOf(context).scale(10) - 10) * 1.5;
    final listPadding = safeBottom + 145 + labelExtra;
    return ScreenFrame(
      minimum: EdgeInsets.only(top: showProfile ? 40 : 45),
      insetBottom: false,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showProfile && user != null)
            OwnAccountProfile(
              user: user,
              bottomPadding: safeBottom + 82 + labelExtra,
              api: widget.api!,
              onPushChanged: (enabled) =>
                  unawaited(_push?.refresh(enabled: enabled, prompt: enabled)),
              loadMedia: _server!.mediaUrl,
              onChanged: (updated) => widget.onProfileChanged?.call(updated),
            )
          else
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SizedBox(
                    height: 44,
                    child: TextField(
                      controller: _search,
                      onChanged: _onQuery,
                      textInputAction: TextInputAction.search,
                      onSubmitted: _server == null
                          ? null
                          : _showVibes
                          ? (_) => _findChannels()
                          : (query) {
                              if (query.trim().isNotEmpty)
                                _pickChat(query: query);
                            },
                      style: const TextStyle(
                        fontSize: 14,
                        height: 19 / 14,
                        letterSpacing: 0,
                      ),
                      textAlignVertical: TextAlignVertical.center,
                      decoration: InputDecoration(
                        hintText: _showVibes
                            ? 'Поиск каналов'
                            : 'Поиск чатов и людей',
                        hintStyle: TextStyle(
                          color: colors[VibicColor.secondaryText],
                        ),
                        prefixIcon: const Center(
                          widthFactor: 1,
                          heightFactor: 1,
                          child: AssetIcon('search', 20),
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 46,
                          minHeight: 44,
                        ),
                        filled: true,
                        fillColor: colors[VibicColor.surface],
                        isDense: true,
                        contentPadding: const EdgeInsets.only(right: 16),
                        border: OutlineInputBorder(
                          borderSide: BorderSide.none,
                          borderRadius: BorderRadius.circular(22),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 13),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 12,
                      children: [
                        if (_showVibes)
                          _ChatFilterChip(
                            _publicSearch ? 'Вайбы' : 'Мои вайбы',
                            width: 110,
                            selected: true,
                          )
                        else
                          for (final filter in ChatFilter.values)
                            _ChatFilterChip(
                              filter.label,
                              width: filter.width,
                              selected: _filter == filter,
                              onPressed: () => setState(() => _filter = filter),
                            ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: _server != null
                      ? _serverList(chats, listPadding)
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
                          padding: EdgeInsets.only(bottom: listPadding),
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
              bottom: safeBottom + 4,
              left: 0,
              right: 0,
              child: Center(
                child: _ChatNavigation(
                  onAccount: _server != null && user != null && !showProfile
                      ? () => _selectTab(_HomeTab.profile)
                      : null,
                  onChats: _tab != _HomeTab.chats
                      ? () => _selectTab(_HomeTab.chats)
                      : null,
                  onVibes: _server != null && !_showVibes
                      ? () => _selectTab(_HomeTab.vibes)
                      : null,
                  tab: _tab,
                  profileInitial: user == null
                      ? 'S'
                      : chatInitials(displayName(user)),
                ),
              ),
            ),
            if (!showProfile)
              Positioned(
                bottom: safeBottom + 81 + labelExtra,
                right: 16,
                child: SizedBox.square(
                  dimension: 54,
                  child: FloatingActionButton(
                    onPressed: _pickChat,
                    tooltip: 'Новый чат',
                    backgroundColor: colors[VibicColor.composeAction],
                    elevation: 0,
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

  Widget _serverList(List<PreviewChat> chats, double listPadding) {
    final issue = _publicSearch ? _channelError : _loadError;
    final reload = _publicSearch ? _findChannels : _loadChats;
    if (_chats.isEmpty &&
        !_showVibes &&
        _query.isEmpty &&
        _filter == ChatFilter.all) {
      if (_loadingChats) return const ChatListSkeleton();
      return ChatListNotice(
        kind: issue == null
            ? ChatNotice.empty
            : issue.connectionFailed
            ? ChatNotice.offline
            : ChatNotice.error,
        onAction: issue == null ? _pickChat : _loadChats,
        onRefresh: _loadChats,
      );
    }
    if (_publicSearch
        ? _findingChannels && chats.isEmpty
        : _loadingChats && _chats.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = issue?.message;
    final book = _phoneBook!;
    final searchContacts =
        !_showVibes && _query.isNotEmpty && !_query.startsWith('@');
    final contactMatches = searchContacts
        ? book.search(_query, limit: 5)
        : const <PhoneContact>[];
    return RefreshIndicator(
      onRefresh: reload,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.only(bottom: listPadding),
        children: [
          if (_openingContact || _openingChannel || _findingChannels)
            const LinearProgressIndicator(),
          if (error != null)
            ListTile(
              title: Text(error),
              trailing: TextButton(
                onPressed: reload,
                child: const Text('Повторить'),
              ),
            ),
          if (contactMatches.isNotEmpty) ...[
            const ListTile(dense: true, title: Text('Контакты телефона')),
            for (final contact in contactMatches.take(4))
              PhoneContactTile(
                contact,
                onTap: _openingContact || book.loading
                    ? null
                    : () => _openContact(contact),
              ),
            if (contactMatches.length > 4)
              TextButton(
                onPressed: () => _pickChat(query: _search.text),
                child: const Text('Все совпадения в контактах'),
              ),
          ] else if (searchContacts && !book.imported && !book.loading)
            ListTile(
              leading: const AssetIcon('profile-contacts', 20),
              title: const Text('Искать в контактах телефона'),
              onTap: () => _pickChat(query: _search.text),
            ),
          if (error == null && chats.isEmpty && contactMatches.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: Text(
                  _showVibes ? 'Вайбы не найдены' : 'Чаты не найдены',
                ),
              ),
            ),
          for (final chat in chats)
            _ChatRow(
              chat: chat,
              preview: chat.preview,
              time: chat.time,
              onTap: () => _publicSearch ? _openChannel(chat) : _openChat(chat),
              loadMedia: _server?.mediaUrl,
            ),
        ],
      ),
    );
  }
}

class _ChatFilterChip extends StatelessWidget {
  const _ChatFilterChip(
    this.label, {
    required this.width,
    required this.selected,
    this.onPressed,
  });

  final String label;
  final double width;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return TextButton(
      style: TextButton.styleFrom(
        foregroundColor: selected
            ? colors[VibicColor.onSelected]
            : colors[VibicColor.secondaryText],
        backgroundColor: selected
            ? colors[VibicColor.selectedFilter]
            : Colors.transparent,
        disabledForegroundColor: colors[VibicColor.onSelected],
        disabledBackgroundColor: colors[VibicColor.selectedFilter],
        minimumSize: Size(width, 34),
        padding: const EdgeInsets.symmetric(horizontal: 11),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15,
          letterSpacing: 0,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
      onPressed: onPressed,
      child: Semantics(selected: selected, child: Text(label)),
    );
  }
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({
    required this.chat,
    required this.preview,
    required this.time,
    required this.onTap,
    this.loadMedia,
    this.inPicker = false,
  });

  final PreviewChat chat;
  final String preview;
  final String time;
  final VoidCallback onTap;
  final Future<Uri> Function(String)? loadMedia;
  final bool inPicker;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: inPicker ? 64 : 73),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 16,
            vertical: inPicker ? 7 : 10,
          ),
          child: Row(
            children: [
              ChatAvatar(
                chat,
                size: inPicker ? 44 : 48,
                initials: inPicker ? chatInitials(chat.name) : null,
                loadMedia: loadMedia,
              ),
              const SizedBox(width: 14),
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
                            child: inPicker
                                ? const AssetIcon('forward-pin', 14)
                                : const AssetIcon('pin', 12),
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
                              fontSize: inPicker ? 13 : 14,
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
                                chat.unread > 99 ? '99+' : '${chat.unread}',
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
  const _ChatNavigation({
    this.onAccount,
    this.onChats,
    this.onVibes,
    required this.tab,
    required this.profileInitial,
  });

  final VoidCallback? onAccount;
  final VoidCallback? onChats;
  final VoidCallback? onVibes;
  final _HomeTab tab;
  final String profileInitial;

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
          _NavigationItem(
            'Чаты',
            AssetIcon(
              'chat',
              23,
              tint: tab == _HomeTab.chats
                  ? null
                  : colors[VibicColor.navigationIcon],
            ),
            selected: tab == _HomeTab.chats,
            onTap: onChats,
          ),
          _NavigationItem(
            'Вайбы',
            AssetIcon(
              'megaphone',
              23,
              tint: tab == _HomeTab.vibes
                  ? colors[VibicColor.selectedNavigationIcon]
                  : null,
            ),
            selected: tab == _HomeTab.vibes,
            onTap: onVibes,
          ),
          _NavigationItem(
            'Профиль',
            CircleAvatar(
              radius: 13,
              backgroundColor: tab == _HomeTab.profile
                  ? const Color(0xffb260f3)
                  : colors[VibicColor.profileAvatar],
              child: Text(
                profileInitial.characters.take(1).toString(),
                style: TextStyle(
                  color: tab == _HomeTab.profile
                      ? const Color(0xff2a1838)
                      : colors[VibicColor.text],
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
            selected: tab == _HomeTab.profile,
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
      minimum: const EdgeInsets.only(top: 44, bottom: 24),
      child: Column(
        children: [
          SizedBox(
            height: 44,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: Text(
                    'Переслать',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: colors[VibicColor.newChatText],
                    ),
                  ),
                ),
                Positioned(
                  left: 12,
                  child: IconButton(
                    tooltip: 'Назад',
                    onPressed: () => Navigator.pop(context),
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(44),
                      padding: EdgeInsets.zero,
                      backgroundColor: colors[VibicColor.loginSurface],
                    ),
                    icon: Text(
                      '‹',
                      style: TextStyle(
                        fontSize: 30,
                        color: colors[VibicColor.newChatText],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              height: 46,
              child: TextField(
                onChanged: (value) =>
                    setState(() => query = value.trim().toLowerCase()),
                style: const TextStyle(fontSize: 15, height: 19 / 15),
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration(
                  hintText: 'Поиск по чатам',
                  hintStyle: TextStyle(
                    color: colors[VibicColor.loginSecondary],
                  ),
                  prefixIcon: const Center(
                    widthFactor: 1,
                    child: AssetIcon('search', 16),
                  ),
                  prefixIconConstraints: const BoxConstraints(minWidth: 42),
                  filled: true,
                  fillColor: colors[VibicColor.loginSurface],
                  isDense: true,
                  contentPadding: const EdgeInsets.only(right: 16),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(23),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: matches.isEmpty
                ? const Center(child: Text('Чаты не найдены'))
                : ListView.builder(
                    padding: const EdgeInsets.only(top: 17),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final chat = matches[index];
                      final latest = widget.sent[chat]?.last;
                      return _ChatRow(
                        chat: chat,
                        preview: latest?.preview ?? chat.preview,
                        time: latest?.time ?? chat.time,
                        inPicker: true,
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
