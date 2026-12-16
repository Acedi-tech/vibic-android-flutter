import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'account_profile.dart';
import 'chat_api.dart';
import 'chat_folders.dart';
import 'chat_realtime.dart';
import 'chat_list_state.dart';
import 'conversation.dart';
import 'demo_chats.dart';
import 'demo_space.dart';
import 'prototype_tools.dart';
import 'firebase_push_device.dart';
import 'ios_glass_selector.dart';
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
  const ChatsScreen({this.api, this.user, this.onProfileChanged, super.key})
    : space = null,
      _previewProfile = null,
      _creationApi = null;

  const ChatsScreen.preview({
    this.space,
    required Widget Function(double) profile,
    required ChatApi creationApi,
    required VibicJson this.user,
    super.key,
  }) : api = null,
       onProfileChanged = null,
       _creationApi = creationApi,
       _previewProfile = profile;

  final DemoSpace? space;
  final Widget Function(double)? _previewProfile;
  final ChatApi? _creationApi;

  final VibicApi? api;
  final VibicJson? user;
  final ValueChanged<VibicJson>? onProfileChanged;

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  ChatFilter _filter = ChatFilter.all;
  List<ChatFolder> _folders = const [];
  ChatFolder? _selectedFolder;
  FolderStore? _folderStore;
  late final Future<void> _folderLoad;
  bool _folderError = false;

  Future<void> _readFolders() async {
    final session = widget.api?.activeSession;
    if (session == null) return;
    final store = _folderStore = FolderStore(session.server, session.account);
    try {
      final folders = await store.read();
      if (mounted && widget.api?.activeSession == session) {
        setState(() {
          _folders = folders;
          _folderError = false;
        });
      }
    } catch (_) {
      _folderError = true;
    }
  }

  Future<void> _manageFolders() async {
    FocusScope.of(context).unfocus();
    await _folderLoad;
    if (!mounted) return;
    if (_folderError) await _readFolders();
    if (!mounted) return;
    if (_folderError) {
      notice(context, 'Не удалось открыть папки. Попробуйте ещё раз.');
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ChatFoldersPage(
          chats: _chats.where((c) => !c.isChannel).toList(),
          folders: _folders,
          loadMedia: _server?.mediaUrl,
          onSave: (next) async {
            await _folderStore?.write(next);
            if (!mounted) return;
            setState(() {
              _folders = next;
              _selectedFolder = next
                  .where((f) => f.id == _selectedFolder?.id)
                  .firstOrNull;
            });
          },
        ),
      ),
    );
  }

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
  bool get _publicSearch => _showVibes && _server != null && _commonVibes;
  bool get _canSearchChannels => _publicSearch && _query.runes.length >= 3;
  late final _server = widget.api == null ? null : ChatApi(widget.api!);
  late final _phoneBook = _server == null ? null : PhoneBook();
  bool _openingContact = false;
  DemoSpace? get _space => widget.space;
  bool _commonVibes = false;
  late List<PreviewChat> _chats =
      _space?.chats ?? (_server == null ? [...demoChats] : []);
  PreviewChat _view(PreviewChat chat) => _space?.rooms[chat]?.view ?? chat;
  PreviewMessage? _latest(PreviewChat chat) =>
      (_space?.histories[chat] ?? _sent[chat])?.lastOrNull;
  void _openLink(String link) {
    if (!mounted || _space == null) return;
    final space = _space!;
    final invite = space.lookup(link);
    final username = Uri.parse(link).pathSegments.first;
    final target =
        invite?.room.source ??
        [
          ..._chats,
          ...demoChannels,
        ].where((c) => c.username == username).firstOrNull;
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (username == widget.user?['username']) {
      _selectTab(_HomeTab.profile);
      return;
    }
    if (target == null || invite != null && !invite.valid) {
      notice(context, 'Ссылка недоступна в этом демосеансе');
      return;
    }
    if (invite != null && !_chats.contains(target)) {
      showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Вступить в «${invite.room.name}»?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Вступить'),
            ),
          ],
        ),
      ).then((ok) {
        if (mounted && ok == true && space.join(invite)) {
          _selectTab(_HomeTab.chats);
          _openChat(target);
        }
      });
    } else {
      _openChat(target);
    }
  }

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
    _folderLoad = _readFolders();
    _space?.openLink = _openLink;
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
    _space?.openLink = null;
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

  void _selectVibes(bool common) {
    if (_commonVibes == common) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _resetChannels();
      _commonVibes = common;
    });
    if (_canSearchChannels) unawaited(_findChannels());
  }

  void _onQuery(String value) {
    final trimmed = value.trim();
    if (_query == trimmed.toLowerCase()) return;
    setState(() {
      _resetChannels();
      _query = trimmed.toLowerCase();
      if (_canSearchChannels) {
        _findingChannels = true;
        _channelDebounce = Timer(
          const Duration(milliseconds: 350),
          _findChannels,
        );
      }
    });
  }

  Future<void> _findChannels() async {
    if (!mounted || !_canSearchChannels) return;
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
      _commonVibes = false;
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
    final pool = _showVibes && _space != null
        ? (_commonVibes ? demoChannels : _chats)
        : _chats;
    return pool.where((chat) {
      if (_showVibes != chat.isChannel) return false;
      if (_showVibes && !_commonVibes && chat.isGuest) return false;
      if (!_showVibes &&
          _selectedFolder != null &&
          !_selectedFolder!.contains(chat))
        return false;
      final matchesFilter = switch (_filter) {
        ChatFilter.all => true,
        ChatFilter.personal => chat.type == ChatType.personal,
        ChatFilter.communities => chat.type == ChatType.community,
      };
      return (_showVibes || matchesFilter) &&
          (_view(chat).name.toLowerCase().contains(_query) ||
              (chat.username != null && '@${chat.username}'.contains(_query)) ||
              (_latest(chat)?.preview ?? chat.preview).toLowerCase().contains(
                _query,
              ));
    });
  }

  Widget _trendList(List<PreviewChat> chats, double bottom) {
    final palette = VibicPalette.of(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottom),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Топ-100',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              'Прирост за 24 часа',
              style: TextStyle(
                fontSize: 12,
                color: palette[VibicColor.secondaryText],
              ),
            ),
          ],
        ),
        if (chats.isEmpty) const Center(child: Text('Вайбы не найдены')),
        for (final chat in chats)
          Builder(
            builder: (context) {
              final rank = demoChannels.indexOf(chat);
              final item = trends[rank];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(width: 22, child: Text('${rank + 1}')),
                    ChatAvatar(chat, size: 40),
                  ],
                ),
                title: Text(
                  chat.name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
                subtitle: Text(
                  '${item.$5} тыс. подписчиков',
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: Text(
                  '+${item.$6}',
                  style: TextStyle(
                    color: palette[VibicColor.online],
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onTap: () => _openChat(chat),
              );
            },
          ),
      ],
    );
  }

  Future<void> _openNotification(String chatId) async {
    final request = ++_notificationRequest;
    try {
      final chat = await _server!.resolveNotification(chatId);
      if (!mounted ||
          request != _notificationRequest ||
          widget.api!.sessionExpired.value)
        return;
      _selectTab(chat.isChannel ? _HomeTab.vibes : _HomeTab.chats);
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
    final space = _space;
    if (space != null) {
      space.read.add(chat);
      if (chat.type == ChatType.personal && !_chats.contains(chat))
        _chats.add(chat);
    }
    final route = MaterialPageRoute<void>(
      builder: (context) => ConversationScreen(
        chat: chat,
        space: space,
        onOpenLocal: (destination) => _openChat(destination, replace: true),
        api: _server,
        sent: _server == null ? _sent[chat] ?? const [] : const [],
        pinnedIndices: _server == null ? _pins.putIfAbsent(chat, () => []) : [],
        contactPreferences: _server == null
            ? _contacts.putIfAbsent(chat, PreviewContactPreferences.new)
            : null,
        onForward: (message) => _forward(chat, message),
        onSend: (message) {
          if (!mounted || _server != null || space != null) return;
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
    if (mounted && space != null) setState(() {});
    if (mounted && _server != null) await _loadChats();
  }

  Future<void> _forward(PreviewChat source, PreviewMessage message) async {
    if (!message.canForward) return;
    final destination = await Navigator.of(context).push<PreviewChat>(
      MaterialPageRoute(
        builder: (_) => _RecipientPicker(
          chats: _chats
              .where(
                (chat) =>
                    chat.canSend &&
                    _space?.blocked.containsKey(chat.peerId) != true,
              )
              .toList(),
          sent: _space?.histories ?? _sent,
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
      invite: message.invite,
      waveform: message.waveform,
      outgoing: true,
      forwardedFrom:
          message.forwardedFrom ?? (message.outgoing ? 'Вы' : source.name),
    );
    setState(
      () =>
          (_space?.history(destination) ??
                  _sent.putIfAbsent(destination, () => []))
              .add(forwarded),
    );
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
          creationApi: widget._creationApi,
          api: server,
          phoneBook: _phoneBook,
          people: _chats
              .where((chat) => chat.type == ChatType.personal)
              .toList(),
          initialQuery: query,
        ),
      ),
    );
    if (!mounted || chat == null) return;
    if (chat.isChannel) {
      _selectTab(_HomeTab.vibes);
      if (server != null && !_chats.any((c) => c.serverId == chat.serverId)) {
        setState(() => _chats = [chat, ..._chats]);
      }
    }
    if (server == null && chat.type == ChatType.community) {
      setState(() {
        if (_space != null) {
          _space!.addRoom(chat);
        } else {
          _chats.insert(0, chat);
        }
        _commonVibes = false;
        if (!chat.isChannel) _tab = _HomeTab.chats;
        _filter = ChatFilter.all;
        _selectedFolder = null;
        _search.clear();
        _query = '';
      });
    }
    _openChat(chat);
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
          if (showProfile && widget._previewProfile != null)
            widget._previewProfile!(safeBottom + 82 + labelExtra)
          else if (showProfile && user != null)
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
                          ? (_) {
                              FocusScope.of(context).unfocus();
                              if (_query.isNotEmpty && chats.length == 1)
                                _openChat(chats.single);
                            }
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
                    child: Row(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            key: ValueKey(_showVibes),
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              spacing: MediaQuery.sizeOf(context).width < 350
                                  ? 2
                                  : 8,
                              children: [
                                if (_showVibes)
                                  for (final common in [false, true])
                                    _ChatFilterChip(
                                      common ? 'Общие вайбы' : 'Мои вайбы',
                                      width: common ? 120 : 100,
                                      selected: common == _commonVibes,
                                      onPressed: () => _selectVibes(common),
                                    )
                                else ...[
                                  for (final filter in ChatFilter.values)
                                    _ChatFilterChip(
                                      filter.label,
                                      width: filter.width,
                                      fixed: true,
                                      selected:
                                          _selectedFolder == null &&
                                          _filter == filter,
                                      onPressed: () => setState(() {
                                        _filter = filter;
                                        _selectedFolder = null;
                                      }),
                                    ),
                                  for (final folder in _folders)
                                    _ChatFilterChip(
                                      folder.name,
                                      width: 60,
                                      selected: _selectedFolder == folder,
                                      onPressed: () => setState(() {
                                        _filter = ChatFilter.all;
                                        _selectedFolder = folder;
                                      }),
                                    ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        if (!_showVibes)
                          SizedBox(
                            width: 40,
                            height: 36,
                            child: IconButton(
                              onPressed: _manageFolders,
                              tooltip: 'Папки чатов',
                              padding: EdgeInsets.zero,
                              icon: const Icon(Icons.folder_outlined, size: 22),
                              color: colors[VibicColor.secondaryText],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: _server != null
                      ? _serverList(chats, listPadding)
                      : _showVibes && _space != null && _commonVibes
                      ? _trendList(chats, listPadding)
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
                            final latest = _latest(chat);
                            final cleared =
                                _space?.histories[chat]?.isEmpty == true;
                            return _ChatRow(
                              chat: _view(chat),
                              hasRead: _space?.read.contains(chat) ?? false,
                              preview: cleared
                                  ? ''
                                  : latest?.preview ?? chat.preview,
                              time: cleared ? '' : latest?.time ?? chat.time,
                              onTap: () => _openChat(chat),
                            );
                          },
                        ),
                ),
              ],
            ),
          if (MediaQuery.viewInsetsOf(context).bottom == 0) ...[
            Positioned(
              key: const ValueKey('chat-navigation'),
              bottom: safeBottom + 4,
              left: 0,
              right: 0,
              child: Center(
                child: _ChatNavigation(
                  onAccount:
                      (_server != null || widget._previewProfile != null) &&
                          user != null &&
                          !showProfile
                      ? () => _selectTab(_HomeTab.profile)
                      : null,
                  onChats: _tab != _HomeTab.chats
                      ? () => _selectTab(_HomeTab.chats)
                      : null,
                  onVibes:
                      (_server != null || widget._previewProfile != null) &&
                          !_showVibes
                      ? () => _selectTab(_HomeTab.vibes)
                      : null,
                  tab: _tab,
                  photo: _space == null
                      ? null
                      : (user?['avatar'] as VibicJson?)?['bytes'] as Uint8List?,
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
    if (chats.isEmpty &&
        !_showVibes &&
        _query.isEmpty &&
        _filter == ChatFilter.all &&
        _selectedFolder == null) {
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
        !_showVibes &&
        _selectedFolder == null &&
        _query.isNotEmpty &&
        !_query.startsWith('@');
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
                  _publicSearch && !_canSearchChannels
                      ? 'Введите от 3 символов названия или @имени вайба'
                      : _showVibes
                      ? 'Вайбы не найдены'
                      : 'Чаты не найдены',
                  textAlign: TextAlign.center,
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
    this.fixed = false,
    required this.selected,
    this.onPressed,
  });

  final String label;
  final double width;
  final bool fixed;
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
        padding: EdgeInsets.symmetric(horizontal: fixed ? 5 : 11),
        fixedSize: fixed && MediaQuery.textScalerOf(context).scale(15) <= 16
            ? Size.fromWidth(width)
            : null,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15,
          letterSpacing: 0,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
      onPressed: onPressed,
      child: Semantics(
        selected: selected,
        child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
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
    this.loadMedia,
    this.hasRead = false,
    this.inPicker = false,
  });

  final PreviewChat chat;
  final String preview;
  final String time;
  final VoidCallback onTap;
  final Future<Uri> Function(String)? loadMedia;
  final bool inPicker, hasRead;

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
                        if (!hasRead && chat.unread > 0)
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
    required this.photo,
    required this.profileInitial,
  });

  final VoidCallback? onAccount;
  final VoidCallback? onChats;
  final VoidCallback? onVibes;
  final _HomeTab tab;
  final Uint8List? photo;
  final String profileInitial;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final theme = Theme.of(context);
    final glass = theme.platform == TargetPlatform.iOS;
    final radius = BorderRadius.circular(29);
    Widget items(int index, bool pressed) {
      final highlighted = _HomeTab.values[index];
      return Row(
        children: [
          _NavigationItem(
            _HomeTab.chats,
            'Чаты',
            AssetIcon(
              'chat',
              23,
              tint: highlighted == _HomeTab.chats
                  ? null
                  : colors[VibicColor.navigationIcon],
            ),
            selected: tab == _HomeTab.chats,
            highlighted: highlighted == _HomeTab.chats,
            pressed: pressed,
            onTap: onChats,
          ),
          _NavigationItem(
            _HomeTab.vibes,
            'Вайбы',
            AssetIcon(
              'megaphone',
              23,
              tint: highlighted == _HomeTab.vibes
                  ? colors[VibicColor.selectedNavigationIcon]
                  : null,
            ),
            selected: tab == _HomeTab.vibes,
            highlighted: highlighted == _HomeTab.vibes,
            pressed: pressed,
            onTap: onVibes,
          ),
          _NavigationItem(
            _HomeTab.profile,
            'Профиль',
            CircleAvatar(
              radius: 13,
              backgroundColor: highlighted == _HomeTab.profile
                  ? const Color(0xffb260f3)
                  : colors[VibicColor.profileAvatar],
              backgroundImage: photo == null ? null : MemoryImage(photo!),
              child: photo != null
                  ? null
                  : Text(
                      profileInitial.characters.take(1).toString(),
                      style: TextStyle(
                        color: highlighted == _HomeTab.profile
                            ? const Color(0xff2a1838)
                            : colors[VibicColor.text],
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
            ),
            selected: tab == _HomeTab.profile,
            highlighted: highlighted == _HomeTab.profile,
            pressed: pressed,
            onTap: onAccount,
          ),
        ],
      );
    }

    final content = glass
        ? IosGlassSelector(
            index: tab.index,
            actions: [onChats, onVibes, onAccount],
            content: items,
          )
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 9.5),
            child: items(tab.index, false),
          );

    // Clip only the capsule. The list stays visible and scrollable on both sides.
    return Container(
      width: 260,
      decoration: BoxDecoration(
        color: glass ? null : colors[VibicColor.navigation],
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: colors[VibicColor.navigationShadow],
            blurRadius: 7,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: glass
          ? ClipRRect(
              borderRadius: radius,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(
                      color: theme.brightness == Brightness.dark
                          ? const Color(0x94fffaff)
                          : colors[VibicColor.accent].withValues(alpha: 0.32),
                    ),
                    color: colors[VibicColor.background].withValues(
                      alpha: 0.66,
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0x0ae8dbff),
                          Color(0x05a396c4),
                          Color(0x08d4c7f5),
                        ],
                        stops: [0.11538, 0.5, 0.88462],
                      ),
                    ),
                    child: Material(
                      type: MaterialType.transparency,
                      child: content,
                    ),
                  ),
                ),
              ),
            )
          : content,
    );
  }
}

class _SoundWaves extends CustomPainter {
  const _SoundWaves(this.progress, this.color);
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.65;
    final origin = Offset(size.width * .68, size.height * .48);
    for (var i = 0; i < 3; i++) {
      final t = (progress - .19 * i) / .62;
      if (t <= 0 || t >= 1) continue;
      paint.color = color.withValues(alpha: math.sin(math.pi * t));
      canvas.drawArc(
        Rect.fromCircle(center: origin, radius: 7 + 13 * t),
        -.49,
        .98,
        false,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SoundWaves old) =>
      progress != old.progress || color != old.color;
}

class _NavigationItem extends StatelessWidget {
  const _NavigationItem(
    this.tab,
    this.label,
    this.icon, {
    required this.selected,
    required this.highlighted,
    required this.pressed,
    this.onTap,
  });

  final _HomeTab tab;
  final String label;
  final Widget icon;
  final bool selected;
  final bool highlighted;
  final bool pressed;
  final VoidCallback? onTap;

  Widget _animatedIcon(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return icon;
    final tint = VibicPalette.of(context)[VibicColor.selectedNavigationIcon];
    return TweenAnimationBuilder<double>(
      key: ValueKey(highlighted),
      tween: Tween(begin: 0, end: highlighted ? 1 : 0),
      duration: Duration(
        milliseconds: switch (tab) {
          _HomeTab.chats => 320,
          _HomeTab.vibes => 570,
          _HomeTab.profile => 340,
        },
      ),
      builder: (_, t, child) {
        final pulse = math.sin(math.pi * t);
        return switch (tab) {
          _HomeTab.chats => Transform.translate(
            offset: Offset(0, -3.6 * pulse * (1 - t) * 1.7),
            child: Transform.scale(
              scaleX: 1 + .06 * pulse,
              scaleY: 1 - .04 * math.sin(t * 2 * math.pi),
              child: child,
            ),
          ),
          _HomeTab.vibes => CustomPaint(
            foregroundPainter: _SoundWaves(t, tint),
            child: Transform.translate(
              offset: Offset(-2 * pulse, -2 * pulse),
              child: child,
            ),
          ),
          _HomeTab.profile => Transform.scale(
            scale: 1 + .15 * pulse * pulse,
            child: child,
          ),
        };
      },
      child: AnimatedScale(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        scale: pressed && highlighted ? 1.07 : 1,
        child: icon,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final glass = Theme.of(context).platform == TargetPlatform.iOS;
    return Expanded(
      child: Semantics(
        selected: selected,
        enabled: selected || onTap != null,
        child: InkWell(
          onTap: onTap,
          overlayColor: glass
              ? const WidgetStatePropertyAll(Colors.transparent)
              : null,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: glass ? 10 : 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 26,
                  child: Center(child: glass ? _animatedIcon(context) : icon),
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 10,
                    height: glass ? 1.3 : null,
                    letterSpacing: glass ? 0 : null,
                    color: glass
                        ? colors[highlighted
                              ? VibicColor.selectedNavigationIcon
                              : VibicColor.navigationIcon]
                        : colors[selected
                              ? VibicColor.accent
                              : VibicColor.secondaryText],
                    fontWeight: glass
                        ? (highlighted ? FontWeight.w700 : FontWeight.w500)
                        : (selected ? FontWeight.w600 : FontWeight.w400),
                  ),
                ),
              ],
            ),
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
  final _controller = TextEditingController();
  String query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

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
                controller: _controller,
                onChanged: (value) =>
                    setState(() => query = value.trim().toLowerCase()),
                style: const TextStyle(fontSize: 15, height: 19 / 15),
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration(
                  hintText: 'Поиск по чатам',
                  suffixIcon: _controller.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить поиск',
                          icon: const Icon(Icons.cancel, size: 18),
                          color: colors[VibicColor.loginSecondary],
                          onPressed: () {
                            _controller.clear();
                            setState(() => query = '');
                          },
                        ),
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
                ? LayoutBuilder(
                    builder: (_, constraints) => SingleChildScrollView(
                      padding: EdgeInsets.only(
                        top: (constraints.maxHeight * .25).clamp(0.0, 135.0),
                      ),
                      child: Center(
                        child: Column(
                          children: [
                            const Text(
                              'Чаты не найдены',
                              style: TextStyle(
                                fontSize: 18,
                                height: 22 / 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 7),
                            Text(
                              'Попробуйте другое название',
                              style: TextStyle(
                                fontSize: 15,
                                color: colors[VibicColor.loginSecondary],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(top: 17),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final chat = matches[index];
                      final latest = widget.sent[chat]?.lastOrNull;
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
