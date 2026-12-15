import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'chat_api.dart';
import 'chat_photo.dart';
import 'chat_playback.dart';
import 'chat_read_cursor.dart';
import 'chat_realtime.dart';
import 'chat_recording.dart';
import 'chat_upload.dart';
import 'contact_profile.dart';
import 'demo_chats.dart';
import 'history_cache.dart';
import 'keyboard_target.dart';
import 'photo_viewer.dart';
import 'theme.dart';
import 'vibic_api.dart';

enum _MessageAction { forward, togglePin }

class ConversationScreen extends StatefulWidget {
  const ConversationScreen({
    required this.chat,
    required this.sent,
    required this.onSend,
    required this.onForward,
    required this.pinnedIndices,
    this.api,
    this.contactPreferences,
    super.key,
  });

  final PreviewChat chat;
  final ChatApi? api;
  final List<PreviewMessage> sent;
  final ValueChanged<PreviewMessage> onSend;
  final ValueChanged<PreviewMessage> onForward;
  // Preview histories are append-only for the duration of a session.
  final List<int> pinnedIndices;
  final PreviewContactPreferences? contactPreferences;

  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<ConversationScreen> {
  int _shownPin = 0;
  final _draft = TextEditingController();
  final _scroll = ScrollController();
  final _viewportKey = GlobalKey();
  final _unreadAnchor = GlobalKey();
  final _laterChanges = <String, ChatMessageChange>{};
  ChatReadCursor? _reads;
  int? _openingSeq;
  bool _hasNewer = false;
  bool _fillNextPage = false;
  bool _measuring = false;
  bool _leaving = false;
  int _accessRevision = 0;
  double _composerInset = 0;
  late int _readByOthers = widget.chat.readByOthers;
  final _messageKeys = <Object, GlobalKey>{};
  final _realtimeChanges = SplayTreeMap<int, ChatMessageChange>();
  final _deletedIds = <String>{};
  StreamSubscription<RealtimeNotice>? _realtimeSubscription;
  late int? _eventCursor = widget.chat.lastEventSeq;
  late int _clearedSeq = widget.chat.clearedSeq;
  bool _historyReady = false;
  bool _restoredHistory = false;
  Timer? _saveTimer;
  bool _syncing = false;
  bool _syncRequested = false;
  bool _changeFeedAvailable = true;
  bool _loadingHistory = false;
  bool _hasOlder = false;
  bool _sending = false;
  late bool _isGuest = widget.chat.isGuest;
  late bool _canSend = widget.chat.canSend;
  late String? _restriction = widget.chat.restriction;
  late final _online = ValueNotifier(widget.chat.online);
  late bool _muted = widget.api == null
      ? _contactPreferences.muted
      : widget.chat.muted;
  String? _historyError;
  String? _pendingText;
  String? _pendingId;
  late final _contactPreferences =
      widget.contactPreferences ?? PreviewContactPreferences();
  ChatUpload? _upload;
  late final _recorder = ChatRecorder(onSend: _recorded, onError: _showError);
  late final _playback = ChatPlayback(
    onError: () => _showError('Не удалось воспроизвести сообщение.'),
    loadMedia: widget.api?.mediaUrl,
  );
  late final AppLifecycleListener _lifecycle;
  late final List<PreviewMessage> _messages = [
    if (widget.api == null &&
        widget.chat.messages.isEmpty &&
        widget.chat.preview.isNotEmpty)
      PreviewMessage(widget.chat.preview, widget.chat.time),
    ...widget.chat.messages,
    ...widget.sent,
  ];

  @override
  void initState() {
    super.initState();
    if (_restriction case final message?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) == true)
          _showError(message);
      });
    }
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _reads?.retry();
        _scheduleMeasure();
        WidgetsBinding.instance.ensureVisualUpdate();
      },
      onPause: () {
        if (widget.api != null) _online.value = false;
        unawaited(_recorder.finish(send: false));
        unawaited(_playback.pause());
      },
    );
    if (widget.pinnedIndices.isNotEmpty)
      _shownPin = widget.pinnedIndices.length - 1;
    if (widget.api case final server?) {
      final chatId = widget.chat.serverId!;
      if (widget.chat.lastReadSeq case final lastRead? when !_isGuest) {
        _reads = ChatReadCursor(
          math.max(lastRead, _clearedSeq),
          (seq) => server.markRead(chatId, seq),
        );
      }
      _scroll.addListener(_onScroll);
      if (server.realtime case final realtime?) {
        _realtimeSubscription = realtime.events.listen(_onRealtime);
        _syncRequested = true;
      }
      _loadHistory();
    }
  }

  void _onScroll() {
    _scheduleMeasure();
    if (!_scroll.hasClients || _leaving || !_historyReady) return;
    final position = _scroll.position;
    if (!position.isScrollingNotifier.value || position.outOfRange) return;
    final forward = _openingSeq != null;
    if (_hasNewer && forward && position.extentAfter < 80) {
      unawaited(_loadHistory(newer: true));
    } else if (_hasOlder &&
        (forward ? position.extentBefore : position.extentAfter) < 80) {
      unawaited(_loadHistory(older: true));
    }
  }

  void _scheduleMeasure() {
    if (_reads == null || _measuring || _leaving || !mounted) return;
    _measuring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measuring = false;
      if (!mounted ||
          _leaving ||
          _reads == null ||
          !_historyReady ||
          _recorder.type != null ||
          ModalRoute.of(context)?.isCurrent != true ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
        return;
      final viewport = _viewportKey.currentContext?.findRenderObject();
      if (viewport is! RenderBox || !viewport.hasSize || !viewport.attached)
        return;
      if (!_syncing &&
          !_loadingHistory &&
          !_sending &&
          _hasNewer &&
          _scroll.hasClients &&
          _scroll.position.extentAfter == 0 &&
          _fillNextPage) {
        _fillNextPage = false;
        unawaited(_loadHistory(newer: true));
      }
      final bottom = viewport.size.height - _composerInset;
      if (bottom <= 0) return;
      // Cached ListView children exist outside the painted viewport too.
      for (var i = _messages.length - 1; i >= 0; i--) {
        final message = _messages[i];
        final seq = message.serverSeq;
        if (seq == null || seq <= _reads!.confirmed) break;
        final row = _messageKeys[message.serverId]?.currentContext
            ?.findRenderObject();
        if (row is! RenderBox || !row.attached || !row.hasSize) continue;
        final top = row.localToGlobal(Offset.zero, ancestor: viewport).dy;
        final height = row.size.height - _messageSpacing(i);
        if (top < bottom && top + height > 0) {
          _reads!.show(seq);
          break;
        }
      }
    });
  }

  Future<void> _loadHistory({bool older = false, bool newer = false}) async {
    if (_loadingHistory || _sending || _syncing || _leaving) return;
    final before = older ? _messages.firstOrNull?.serverSeq : null;
    final after = newer ? _messages.lastOrNull?.serverSeq : null;
    final around =
        !older &&
            !newer &&
            !_historyReady &&
            widget.chat.unread > 0 &&
            _reads != null
        ? _reads!.confirmed + 1
        : null;
    setState(() {
      _loadingHistory = true;
      _historyError = null;
    });
    try {
      final page = await widget.api!.history(
        widget.chat.serverId!,
        before: before,
        after: after,
        around: around,
        readByOthers: _readByOthers,
      );
      if (!mounted || _leaving) return;
      setState(() {
        _historyReady = true;
        if (!newer) _hasOlder = page.hasOlder;
        if (!older) {
          _hasNewer = page.hasNewer;
          _fillNextPage = _hasNewer && page.messages.isNotEmpty;
        }
        final visible = page.messages.where(_isVisible).toList();
        if (older) {
          _messages.insertAll(0, visible.where((m) => m.serverSeq! < before!));
        } else if (newer) {
          _messages.addAll(visible.where((m) => m.serverSeq! > after!));
        } else {
          _openingSeq =
              around != null && visible.any((m) => m.serverSeq! >= around)
              ? around
              : null;
          _messages
            ..clear()
            ..addAll(visible);
          if (_eventCursor == null) {
            for (final message in _messages) {
              if (message.serverEventSeq case final seq?
                  when seq > (_eventCursor ?? -1)) {
                _eventCursor = seq;
              }
            }
          }
          _messageKeys.removeWhere(
            (key, _) => !_messages.any((message) => message.serverId == key),
          );
        }
      });
      _restoredHistory = false;
      if (!older && _laterChanges.isNotEmpty) {
        final pending = _laterChanges.values.toList();
        _laterChanges.clear();
        _mergeChanges(pending);
      }
      _persistWindow();
    } on VibicProblem catch (error) {
      if (!mounted || _leaving) return;
      if (error.status == 404 || error.status == 403) {
        widget.api?.local?.suspend(widget.chat.serverId!);
        unawaited(_verifyAccess());
      }
      if (!_historyReady &&
          (error.connectionFailed || (error.status ?? 0) >= 500)) {
        if (await _restoreWindow(around)) {
          if (mounted && !_leaving) _showError(error.message);
          return;
        }
      }
      if (!mounted || _leaving) return;
      if (_messages.isEmpty) {
        setState(() => _historyError = error.message);
      } else {
        _showError(error.message);
      }
    } finally {
      if (mounted) {
        setState(() => _loadingHistory = false);
        _processRealtime();
      }
    }
  }

  Future<bool> _restoreWindow(int? around) async {
    if (_isGuest) return false;
    final cache = widget.api?.local;
    final cursor = _eventCursor;
    if (cache == null || cursor == null) return false;
    final saved = await cache.restore(
      widget.chat.serverId!,
      minimumEvent: cursor,
      cleared: _clearedSeq,
    );
    if (saved == null ||
        !mounted ||
        _leaving ||
        _isGuest ||
        saved.messages.isEmpty ||
        _realtimeChanges.isNotEmpty ||
        widget.api?.local != cache)
      return false;
    if (around != null &&
        saved.hasOlder &&
        saved.messages.first.serverSeq! > around)
      return false;
    if (around == null && saved.hasNewer) return false;
    if (around != null &&
        saved.hasNewer &&
        saved.messages.last.serverSeq! < around)
      return false;
    final visible = saved.messages.where(_isVisible).toList();
    if (visible.isEmpty) return false;
    setState(() {
      _messages
        ..clear()
        ..addAll(visible);
      _eventCursor = saved.eventSeq;
      _openingSeq = around;
      _hasOlder = saved.hasOlder;
      _hasNewer = saved.hasNewer;
      _historyReady = true;
      _restoredHistory = true;
    });
    return true;
  }

  void _persistWindow() {
    if (_isGuest) return;
    final cache = widget.api?.local;
    final cursor = _eventCursor;
    if (cache == null ||
        cursor == null ||
        !_historyReady ||
        _leaving ||
        _realtimeChanges.isNotEmpty ||
        _restoredHistory)
      return;
    unawaited(
      cache.save(
        widget.chat.serverId!,
        HistoryWindow(
          _messages,
          eventSeq: cursor,
          hasOlder: _hasOlder,
          hasNewer: _hasNewer,
        ),
        cleared: _clearedSeq,
      ),
    );
  }

  void _scheduleSave() {
    if (widget.api?.local == null || _leaving) return;
    _saveTimer ??= Timer(const Duration(milliseconds: 250), () {
      _saveTimer = null;
      _persistWindow();
    });
  }

  bool _isVisible(PreviewMessage message) =>
      (message.serverSeq ?? 0) > _clearedSeq &&
      !_deletedIds.contains(message.serverId);

  void _clearThrough(int cleared) {
    if (cleared <= _clearedSeq) return;
    setState(() {
      _clearedSeq = cleared;
      unawaited(
        widget.api?.local?.advance(widget.chat.serverId!, cleared: cleared),
      );
      _scheduleSave();
      _reads?.confirm(cleared);
      _laterChanges.removeWhere((_, change) => !_isVisible(change.message!));
      if (_playback.current case final playing? when !_isVisible(playing)) {
        unawaited(_playback.pause());
      }
      _messages.removeWhere((message) => !_isVisible(message));
      final retained = _messages.map((m) => m.serverId).toSet();
      _messageKeys.removeWhere((id, _) => !retained.contains(id));
      if (_messages.isEmpty) {
        _hasOlder = false;
        _hasNewer = false;
        _openingSeq = null;
      }
    });
  }

  void _closeRemovedChat() {
    if (_leaving || !mounted) return;
    _leaving = true;
    _upload?.cancel();
    unawaited(widget.api?.local?.revoke(widget.chat.serverId!));
    _reads?.close(flush: false);
    unawaited(_playback.pause());
    unawaited(_recorder.finish(send: false));
    _draft.clear();
    setState(() {
      _canSend = false;
      _messages.clear();
      _messageKeys.clear();
      _laterChanges.clear();
      _realtimeChanges.clear();
    });
    final route = ModalRoute.of(context);
    if (route != null && route.isActive && !route.isFirst) {
      Navigator.of(context).removeRoute(route);
    }
  }

  void _setCanSend(bool allowed) {
    if (_canSend == allowed) return;
    if (!allowed) {
      _upload?.cancel();
      FocusScope.of(context).unfocus();
      unawaited(_recorder.finish(send: false));
    }
    setState(() => _canSend = allowed);
  }

  void _applySnapshot(PreviewChat chat, {bool sync = true}) {
    if (_muted != chat.muted) setState(() => _muted = chat.muted);
    if (_restriction != chat.restriction) {
      _restriction = chat.restriction;
      if (_restriction case final message?) _showError(message);
    }
    if (widget.chat.type == ChatType.personal &&
        chat.type == ChatType.personal) {
      _setCanSend(chat.canSend && chat.peerId == widget.chat.peerId);
    }
    if (widget.chat.type == ChatType.community &&
        chat.type == ChatType.community &&
        !widget.chat.isChannel &&
        !chat.isChannel) {
      _setCanSend(chat.canSend);
    }
    if (widget.chat.isChannel && chat.isChannel) {
      _isGuest = chat.isGuest;
      if (_isGuest) {
        _reads?.close(flush: false);
        _reads = null;
        _saveTimer?.cancel();
        unawaited(widget.api?.local?.revoke(chat.serverId!));
      } else if (chat.lastReadSeq case final int seq) {
        _reads ??= ChatReadCursor(
          math.max(seq, _clearedSeq),
          (next) => widget.api!.markRead(chat.serverId!, next),
        );
        _scheduleMeasure();
      }
      _setCanSend(chat.canSend);
    }
    if (widget.chat.peerId != null && widget.chat.peerId == chat.peerId) {
      _online.value = chat.online;
    }
    _reads?.confirm(chat.lastReadSeq ?? 0);
    _clearThrough(chat.clearedSeq);
    if (!chat.isChannel && chat.readByOthers > _readByOthers) {
      setState(() => _readByOthers = chat.readByOthers);
    }
    if (sync && (chat.lastEventSeq ?? 0) > (_eventCursor ?? 0)) {
      _syncRequested = true;
      _processRealtime();
    }
  }

  Future<void> _verifyAccess() async {
    final revision = ++_accessRevision;
    try {
      final chat = await widget.api!.getChat(widget.chat.serverId!);
      if (!mounted || _leaving || revision != _accessRevision) return;
      unawaited(widget.api?.local?.confirm(chat));
      _applySnapshot(chat, sync: false);
    } on VibicProblem catch (error) {
      if (error.status == 404 && revision == _accessRevision)
        _closeRemovedChat();
    }
  }

  void _onRealtime(RealtimeNotice notice) {
    if (!mounted || _leaving) return;
    if (notice is RealtimeFrame && notice.type == 'presence') {
      final payload = notice.payload;
      if (widget.chat.type == ChatType.personal &&
          widget.chat.peerId != null &&
          payload['user_id'] == widget.chat.peerId &&
          payload['online'] is bool) {
        _online.value = payload['online'] as bool;
      }
      return;
    }
    if (notice is RefreshedChats) {
      final current = notice.chats
          .where((c) => c.serverId == widget.chat.serverId)
          .firstOrNull;
      if (current == null) {
        // Missing from the list is not evidence of revocation (SY1).
        unawaited(_verifyAccess());
      } else {
        _accessRevision++;
        _applySnapshot(current);
      }
      return;
    }
    if (notice is RealtimeSync) {
      if (notice.disconnected) _online.value = false;
      _reads?.retry();
      _syncRequested = true;
      if (!_historyReady) {
        unawaited(_loadHistory());
        return;
      }
    } else if (notice case final RealtimeFrame frame
        when frame.chatId == widget.chat.serverId) {
      if (frame.type == 'chat.removed' &&
          widget.chat.type == ChatType.community &&
          const {
            'self_left',
            'removed_by_admin',
            'chat_deleted',
            'channel_banned',
          }.contains(frame.payload['reason'])) {
        _closeRemovedChat();
        return;
      }
      if (frame.type == 'read' &&
          !widget.chat.isChannel &&
          frame.payload['user_id'] is String &&
          (frame.payload['user_id'] as String).isNotEmpty &&
          frame.payload['seq'] is int) {
        final seq = frame.payload['seq'] as int;
        if (seq > _readByOthers) setState(() => _readByOthers = seq);
        return;
      }
      if (frame.type == 'chat.updated') {
        if (frame.payload['last_read_seq'] case final int seq)
          _reads?.confirm(seq);
        final role = frame.payload['my_role'];
        final muted = frame.payload['muted'];
        if (widget.chat.isChannel && frame.payload.containsKey('my_role')) {
          _accessRevision++;
          _setCanSend(
            _restriction == null && (role == 'owner' || role == 'admin'),
          );
        }
        if (muted is bool && _muted != muted) setState(() => _muted = muted);
      }
      if (frame.type == 'chat.updated' && frame.payload['cleared_seq'] is int) {
        _clearThrough(frame.payload['cleared_seq'] as int);
      }
      final change = widget.api!.messageChange(
        frame,
        readByOthers: _readByOthers,
      );
      if (change == null || change.eventSeq <= (_eventCursor ?? -1)) return;
      _realtimeChanges[change.eventSeq] = change;
    } else {
      return;
    }
    _processRealtime();
  }

  void _processRealtime() {
    if (_leaving || !_historyReady || _loadingHistory || _syncing) return;
    _applyQueuedChanges();
    if (_syncRequested || _realtimeChanges.isNotEmpty)
      unawaited(_syncHistory());
  }

  void _applyQueuedChanges({bool allowGaps = false}) {
    final changes = <ChatMessageChange>[];
    while (_realtimeChanges.isNotEmpty) {
      final eventSeq = _realtimeChanges.firstKey()!;
      final cursor = _eventCursor;
      if (cursor != null && eventSeq <= cursor) {
        _realtimeChanges.remove(eventSeq);
        continue;
      }
      if (!allowGaps && (cursor == null || eventSeq > cursor + 1)) break;
      changes.add(_realtimeChanges.remove(eventSeq)!);
      _eventCursor = eventSeq;
    }
    _mergeChanges(changes);
    if (changes.isNotEmpty && !allowGaps) _scheduleSave();
  }

  void _mergeChanges(List<ChatMessageChange> changes) {
    if (changes.isEmpty || _leaving) return;
    setState(() {
      for (final change in changes) {
        final index = _messages.indexWhere(
          (message) => message.serverId == change.id,
        );
        final message = change.message;
        if (message == null) {
          if (_playback.current?.serverId == change.id)
            unawaited(_playback.pause());
          _deletedIds.add(change.id);
          _laterChanges.remove(change.id);
          if (index >= 0) _messages.removeAt(index);
          _messageKeys.remove(change.id);
        } else if (_isVisible(message)) {
          if (index >= 0) {
            if ((_messages[index].serverEventSeq ?? -1) < change.eventSeq) {
              _messages[index] = message;
            }
          } else if (_hasNewer &&
              message.serverSeq! > (_messages.lastOrNull?.serverSeq ?? 0)) {
            // A live tail must not bridge unseen pages or advance the read cursor.
            if ((_laterChanges[change.id]?.eventSeq ?? -1) < change.eventSeq) {
              _laterChanges[change.id] = change;
            }
          } else if (!_hasOlder ||
              message.serverSeq! >= (_messages.firstOrNull?.serverSeq ?? 0)) {
            _messages.add(message);
          }
        }
      }
      _messages.sort((a, b) => a.serverSeq!.compareTo(b.serverSeq!));
    });
  }

  Future<void> _syncHistory() async {
    _syncing = true;
    _syncRequested = false;
    try {
      final server = widget.api!;
      final chatId = widget.chat.serverId!;
      if (_eventCursor != null && _changeFeedAvailable) {
        try {
          bool hasMore;
          do {
            final since = _eventCursor!;
            final page = await server.changes(
              chatId,
              since: since,
              readByOthers: _readByOthers,
            );
            if (!mounted || _leaving) return;
            final changes =
                page.items.where((event) => event.eventSeq > since).toList()
                  ..sort((a, b) => a.eventSeq.compareTo(b.eventSeq));
            _mergeChanges(changes);
            _eventCursor = changes.lastOrNull?.eventSeq ?? since;
            if (changes.isNotEmpty) {
              _restoredHistory = false;
              _scheduleSave();
            }
            hasMore = page.hasMore && _eventCursor! > since;
          } while (hasMore);
          return;
        } on VibicProblem catch (error) {
          if (error.status != 404 && error.status != 405 && error.status != 501)
            rethrow;
          if (error.status == 404) {
            await _verifyAccess();
            return;
          }
          _changeFeedAvailable = false;
        }
      }
      if (!_hasNewer) {
        await _syncWithHistory(server, chatId);
        if (mounted && !_leaving) _applyQueuedChanges(allowGaps: true);
      }
    } on VibicProblem {
      // The next reconnect or periodic sync retries from the last known event.
    } finally {
      _syncing = false;
      if (mounted && !_leaving) {
        _scheduleMeasure();
        if (_fillNextPage) WidgetsBinding.instance.ensureVisualUpdate();
        _applyQueuedChanges();
        // Show received frames even if the HTTP catch-up is temporarily
        // unavailable. Keep the cursor unchanged across unresolved gaps.
        _mergeChanges(_realtimeChanges.values.toList());
        if (_syncRequested) _processRealtime();
      }
    }
  }

  Future<void> _syncWithHistory(ChatApi server, String chatId) async {
    var after = _messages.lastOrNull?.serverSeq;
    bool hasNewer;
    do {
      final page = await server.history(
        chatId,
        after: after,
        readByOthers: _readByOthers,
      );
      if (!mounted || _leaving) return;
      if (after == null) _hasOlder = page.hasOlder;
      _mergeChanges([
        for (final message in page.messages)
          ChatMessageChange(
            message.serverId!,
            message.serverEventSeq ?? 0,
            message,
          ),
      ]);
      final next = page.messages.lastOrNull?.serverSeq;
      hasNewer = page.hasNewer && next != null && next > (after ?? -1);
      after = next;
    } while (hasNewer);
  }

  void _scrollToLatest() {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.hasContentDimensions) return;
    final latest = _openingSeq == null
        ? position.minScrollExtent
        : position.maxScrollExtent;
    if (position.pixels != latest) {
      if (MediaQuery.disableAnimationsOf(context)) {
        position.jumpTo(latest);
        return;
      }
      position.animateTo(
        latest,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _togglePin(int index) {
    setState(() {
      final pins = widget.pinnedIndices;
      if (pins.remove(index)) {
        _shownPin = pins.isEmpty ? 0 : pins.length - 1;
      } else {
        pins.add(index);
        _shownPin = pins.length - 1;
      }
    });
  }

  Future<void> _actions(int index) async {
    final message = _messages[index];
    if (widget.api != null && !message.canForward) return;
    final pinned = widget.pinnedIndices.contains(index);
    final action = await showModalBottomSheet<_MessageAction>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.forward),
              title: const Text('Переслать'),
              onTap: () => Navigator.pop(context, _MessageAction.forward),
            ),
            if (widget.api == null)
              ListTile(
                leading: const AssetIcon('pin', 20),
                title: Text(pinned ? 'Открепить' : 'Закрепить'),
                onTap: () => Navigator.pop(context, _MessageAction.togglePin),
              ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == _MessageAction.forward) {
      _forwardCurrent(message);
    } else {
      _togglePin(index);
    }
  }

  void _forwardCurrent(PreviewMessage original) {
    if (_leaving || !original.canForward) return;
    if (widget.api != null) {
      // A sheet or the viewer can outlive the original message.
      if (!_isVisible(original) || !_messages.contains(original)) return;
    }
    widget.onForward(original);
  }

  void _send() {
    if (!_canSend) return;
    final text = _draft.text.trim();
    if (text.isEmpty) return;
    if (widget.api != null) {
      unawaited(_sendToServer(text));
      return;
    }
    final now = TimeOfDay.now();
    final hours = now.hour.toString().padLeft(2, '0');
    final minutes = now.minute.toString().padLeft(2, '0');
    final message = PreviewMessage(text, '$hours:$minutes', outgoing: true);
    _append(message);
    _draft.clear();
  }

  Future<void> _sendToServer(String text) async {
    if (!_canSend || _sending || _loadingHistory) return;
    if (text.runes.length > 4096) {
      _showError('Сообщение должно содержать не больше 4096 символов.');
      return;
    }
    if (_pendingText != text) {
      _pendingText = text;
      _pendingId = const Uuid().v4();
    }
    setState(() => _sending = true);
    try {
      final message = await widget.api!.send(
        widget.chat.serverId!,
        _pendingId!,
        {'type': 'text', 'content': text},
      );
      if (!mounted || _leaving) return;
      _acceptSent(message);
      _draft.clear();
      _pendingText = null;
      _pendingId = null;
    } on VibicProblem catch (error) {
      if (!mounted || _leaving) return;
      _sendError(error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _acceptSent(PreviewMessage message) {
    if (_isVisible(message) &&
        !_messages.any((previous) => previous.serverId == message.serverId)) {
      if (_hasNewer) {
        _laterChanges[message.serverId!] = ChatMessageChange(
          message.serverId!,
          message.serverEventSeq ?? 0,
          message,
        );
      } else {
        _append(message);
      }
    }
  }

  void _sendError(VibicProblem error) {
    if (widget.chat.type == ChatType.personal &&
        (error.code == 'blocked_by_me' || error.code == 'blocked_by_peer')) {
      _accessRevision++;
      _setCanSend(false);
    }
    _showError(error.message);
  }

  void _recorded(PreviewMessage recording) {
    if (widget.api == null) {
      _append(recording);
      return;
    }
    final upload = _upload!;
    if (!mounted || _leaving || !_canSend) upload.cancel();
    unawaited(_sendRecording(upload, recording));
  }

  Future<void> _sendRecording(
    ChatUpload upload,
    PreviewMessage recording,
  ) async {
    if (mounted) setState(() => _sending = true);
    try {
      final message = await upload.sendRecording(recording);
      if (mounted && !_leaving) _acceptSent(message);
    } on VibicProblem catch (error) {
      if (mounted && !_leaving && error.code != 'upload_cancelled')
        _sendError(error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _append(PreviewMessage message) {
    if (!mounted) return;
    setState(() {
      _messages.add(message);
      if (widget.api != null) {
        _messages.sort((a, b) => a.serverSeq!.compareTo(b.serverSeq!));
      }
    });
    widget.onSend(message);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToLatest());
  }

  void _showError(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _startRecording(MessageType type, {required bool handsFree}) {
    if (_recorder.type != null ||
        _leaving ||
        !_canSend ||
        _sending ||
        _loadingHistory)
      return;
    if (widget.api case final server?) {
      if (type != MessageType.voice) return;
      _upload = ChatUpload(server, widget.chat.serverId!);
    }
    FocusScope.of(context).unfocus();
    unawaited(_playback.pause());
    unawaited(_recorder.start(type, handsFree: handsFree));
  }

  void _openProfile() {
    FocusScope.of(context).unfocus();
    unawaited(_playback.pause());
    final history = List<PreviewMessage>.unmodifiable(_messages);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ValueListenableBuilder<bool>(
          valueListenable: _online,
          builder: (_, online, _) => ContactProfileScreen(
            online: online,
            chat: widget.chat,
            messages: history,
            contactAdded: _contactPreferences.added,
            muted: _muted,
            loadMedia: widget.api?.mediaUrl,
            photos: widget.api?.photos,
            onContactChanged: widget.api == null
                ? (value) => _contactPreferences.added = value
                : null,
            onMuteChanged: (value) async {
              await widget.api?.setMuted(widget.chat.serverId!, value);
              _muted = value;
              _contactPreferences.muted = value;
            },
            onFindMessage: (index) {
              final selected = history[index];
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final currentIndex = _messages.indexWhere(
                  (message) => selected.serverId == null
                      ? identical(message, selected)
                      : message.serverId == selected.serverId,
                );
                unawaited(_showMessage(currentIndex));
              });
            },
          ),
        ),
      ),
    );
  }

  Future<void> _openPhoto(PreviewMessage message) async {
    FocusScope.of(context).unfocus();
    unawaited(_playback.pause());
    final forward = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PhotoViewer(
          asset: message.mediaId == null
              ? 'assets/${message.fullImage ?? message.content}'
              : null,
          mediaId: message.mediaId,
          photos: widget.api?.photos,
          author:
              message.forwardedFrom ??
              (message.outgoing ? 'Вы' : widget.chat.name),
          time: message.createdAt == null
              ? 'Сегодня, ${message.time}'
              : '${_dateLabel(message.createdAt!)}, ${message.time}',
          canForward: message.canForward,
        ),
      ),
    );
    if (mounted && forward == true) _forwardCurrent(message);
  }

  Future<void> _showMessage(int index) async {
    if (index < 0 || index >= _messages.length) return;
    while (mounted && _scroll.hasClients) {
      final anchor =
          _messageKeys[_messages[index].serverId ?? index]?.currentContext;
      if (anchor != null) {
        await Scrollable.ensureVisible(
          anchor,
          alignment: .35,
          duration: const Duration(milliseconds: 200),
        );
        return;
      }
      final position = _scroll.position;
      final current = position.pixels;
      final isOlder = _messages.asMap().entries.any(
        (entry) =>
            entry.key > index &&
            _messageKeys[entry.value.serverId ?? entry.key]?.currentContext !=
                null,
      );
      if (position.viewportDimension <= 0) return;
      final step = position.viewportDimension * .8;
      final next = (current + (isOlder ? step : -step)).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((next - current).abs() < 1) return;
      position.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  @override
  void dispose() {
    unawaited(_realtimeSubscription?.cancel());
    _saveTimer?.cancel();
    _reads?.close(flush: false);
    _lifecycle.dispose();
    _upload?.cancel();
    _recorder.dispose();
    _playback.dispose();
    _online.dispose();
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _recorder,
    builder: (context, _) => _buildConversation(context),
  );

  Widget _buildConversation(BuildContext context) {
    ModalRoute.isCurrentOf(context);
    final colors = VibicPalette.of(context);
    final server = widget.api;
    final canSend = _canSend;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final keyboardTarget = KeyboardTarget.maybeOf(context);
    final closedBottom =
        math.max(24.0, MediaQuery.viewPaddingOf(context).bottom) + 13;
    final composerHeight = math.max(
      50.0,
      MediaQuery.textScalerOf(context).scale(_Composer.fontSize) * 1.25 + 12,
    );
    final composer = RepaintBoundary(
      child: !canSend
          ? const SizedBox.shrink()
          : _Composer(
              controller: _draft,
              onTyping: (text) {
                if (_leaving ||
                    !canSend ||
                    widget.chat.isChannel ||
                    server?.realtime == null ||
                    text.trim().isEmpty ||
                    ModalRoute.isCurrentOf(context) != true ||
                    WidgetsBinding.instance.lifecycleState !=
                        AppLifecycleState.resumed)
                  return;
                server!.realtime!.typing(widget.chat.serverId!);
              },
              onSend: _send,
              onStartRecording: _startRecording,
              recorder: _recorder,
              allowVideo: server == null,
              sending: _sending || _loadingHistory,
            ),
    );
    final recording = _recorder.type != null;
    const clearance = 16.0;

    Widget layout(double inset, Widget composer) {
      final composerBottom = math.max(clearance, closedBottom - inset);
      return Padding(
        padding: EdgeInsets.only(bottom: inset),
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              ignoring: recording,
              child: _history(
                colors,
                canSend ? composerBottom + composerHeight : clearance,
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: composerBottom,
              height: composerHeight,
              child: IgnorePointer(
                ignoring: recording,
                child: Opacity(
                  opacity: recording && !_recorder.video ? 0 : 1,
                  child: composer,
                ),
              ),
            ),
            if (recording)
              Positioned.fill(
                child: ChatRecordingOverlay(
                  recorder: _recorder,
                  composerBottom: composerBottom,
                ),
              ),
          ],
        ),
      );
    }

    return PopScope(
      canPop: !recording,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          if (_saveTimer != null) _persistWindow();
          _leaving = true;
          _upload?.cancel();
          _reads?.close(flush: true);
        }
        if (!didPop && recording) unawaited(_recorder.finish(send: false));
      },
      child: ScreenFrame(
        minimum: const EdgeInsets.only(top: 45),
        insetBottom: false,
        resizeForKeyboard: false,
        child: Column(
          children: [
            IgnorePointer(
              ignoring: recording,
              child: AnimatedOpacity(
                opacity: recording && _recorder.video ? .16 : 1,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                child: ValueListenableBuilder<bool>(
                  valueListenable: _online,
                  builder: (_, online, _) => _ConversationHeader(
                    widget.chat,
                    online: online,
                    onOpenProfile: widget.chat.type == ChatType.personal
                        ? _openProfile
                        : null,
                    onRefresh: server == null ? null : _loadHistory,
                    refreshing: _loadingHistory || _sending,
                    loadMedia: server?.mediaUrl,
                  ),
                ),
              ),
            ),
            if (widget.pinnedIndices.isNotEmpty)
              ListTile(
                dense: true,
                tileColor: colors[VibicColor.surface],
                leading: const AssetIcon('pin', 18),
                title: Text(
                  widget.pinnedIndices.length == 1
                      ? 'Закреплённое сообщение'
                      : 'Закреплённые · ${_shownPin + 1} из ${widget.pinnedIndices.length}',
                  style: TextStyle(color: colors[VibicColor.accent]),
                ),
                subtitle: Text(
                  _messages[widget.pinnedIndices[_shownPin]].preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: widget.pinnedIndices.length > 1
                    ? () => setState(
                        () => _shownPin =
                            (_shownPin + 1) % widget.pinnedIndices.length,
                      )
                    : null,
                trailing: IconButton(
                  tooltip: 'Открепить сообщение',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => _togglePin(widget.pinnedIndices[_shownPin]),
                ),
              ),
            Expanded(
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: keyboardTarget ?? keyboardInset),
                duration:
                    keyboardTarget != null ||
                        MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 55),
                curve: Curves.easeOutCubic,
                child: composer,
                builder: (context, animatedInset, composer) {
                  final inset =
                      keyboardTarget ??
                      animatedInset
                          .clamp(
                            math.max(0.0, keyboardInset - clearance),
                            keyboardInset + clearance,
                          )
                          .toDouble();
                  return layout(inset, composer!);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _history(VibicPalette colors, double composerInset) {
    _composerInset = composerInset;
    _scheduleMeasure();
    final error = _historyError;
    if (_messages.isEmpty && _loadingHistory) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_messages.isEmpty && error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error, textAlign: TextAlign.center),
            TextButton(onPressed: _loadHistory, child: const Text('Повторить')),
          ],
        ),
      );
    }
    final opening = _openingSeq;
    final split = opening == null
        ? _messages.length
        : _messages.indexWhere((m) => m.serverSeq! >= opening);
    final pivot = split < 0 ? _messages.length : split;
    List<Widget> rows(int index, {required bool reverse}) {
      final row = Padding(
        key: _messageKeys.putIfAbsent(
          _messages[index].serverId ?? index,
          GlobalKey.new,
        ),
        padding: EdgeInsets.only(bottom: _messageSpacing(index)),
        child: _MessageBubble(
          _messages[index],
          receipt: _receipt(_messages[index]),
          onActions: () => _actions(index),
          playback: _playback,
          onOpenPhoto: () => _openPhoto(_messages[index]),
          photos: widget.api?.photos,
        ),
      );
      final result = <Widget>[
        if (_messages[index].createdAt case final date?
            when index == 0 ||
                !DateUtils.isSameDay(date, _messages[index - 1].createdAt))
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 0, 0, 18),
            child: Text(
              _dateLabel(date),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: colors[VibicColor.mutedText],
              ),
            ),
          ),

        row,
      ];
      return reverse ? result.reversed.toList() : result;
    }

    final previous = [
      for (var index = pivot - 1; index >= 0; index--)
        ...rows(index, reverse: true),
      if (_hasOlder)
        Center(
          child: TextButton(
            onPressed: _loadingHistory || _sending
                ? null
                : () => _loadHistory(older: true),
            child: const Text('Загрузить предыдущие сообщения'),
          ),
        ),
      if (widget.api == null) const SizedBox(height: 48),
      if (widget.api == null)
        Center(
          child: Text(
            'Сегодня, 19 ноября',
            style: TextStyle(fontSize: 12, color: colors[VibicColor.mutedText]),
          ),
        ),
    ];
    if (opening != null) {
      // Slivers before the center grow upwards. Prepending older messages
      // therefore leaves the first unread row exactly where the user saw it.
      return CustomScrollView(
        key: _viewportKey,
        controller: _scroll,
        center: _unreadAnchor,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 23, 16, 0),
            sliver: SliverList.list(children: previous),
          ),
          SliverPadding(
            key: _unreadAnchor,
            padding: EdgeInsets.fromLTRB(16, 0, 16, 10 + composerInset),
            sliver: SliverList.list(
              children: [
                for (var index = pivot; index < _messages.length; index++)
                  ...rows(index, reverse: false),
              ],
            ),
          ),
        ],
      );
    }
    return ListView(
      key: _viewportKey,
      controller: _scroll,
      reverse: true,
      physics: const _HistoryScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
      padding: EdgeInsets.fromLTRB(16, 23, 16, 10 + composerInset),
      children: previous,
    );
  }

  Widget? _receipt(PreviewMessage message) {
    if (!message.outgoing || widget.chat.isChannel) return null;
    final seq = message.serverSeq;
    final read = message.read || (seq != null && seq <= _readByOthers);
    if (!read && (seq == null || message.serverId == null)) return null;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Semantics(
        label: read ? 'Прочитано' : 'Отправлено',
        child: AssetIcon(
          read ? 'checkcheck' : 'account-check',
          14,
          tint: VibicPalette.of(context)[VibicColor.readIcon],
        ),
      ),
    );
  }

  double _messageSpacing(int index) {
    final next = index + 1;
    if (next == _messages.length) return 14;
    return _messages[next].type == MessageType.photo ? 4 : 14;
  }
}

String _dateLabel(DateTime date) {
  const months = [
    'января',
    'февраля',
    'марта',
    'апреля',
    'мая',
    'июня',
    'июля',
    'августа',
    'сентября',
    'октября',
    'ноября',
    'декабря',
  ];
  final now = DateTime.now();
  final day = '${date.day} ${months[date.month - 1]}';
  if (DateUtils.isSameDay(date, now)) return 'Сегодня, $day';
  if (DateUtils.isSameDay(date, DateTime(now.year, now.month, now.day - 1))) {
    return 'Вчера, $day';
  }
  return date.year == now.year ? day : '$day ${date.year}';
}

class _HistoryScrollPhysics extends ScrollPhysics {
  const _HistoryScrollPhysics({super.parent});

  @override
  _HistoryScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _HistoryScrollPhysics(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    if (!isScrolling &&
        !oldPosition.outOfRange &&
        oldPosition.extentBefore > 0.5 &&
        oldPosition.viewportDimension != newPosition.viewportDimension) {
      // In a reversed history, keep the top visible messages in place while
      // the keyboard changes the viewport's height.
      return (newPosition.maxScrollExtent - oldPosition.extentAfter).clamp(
        newPosition.minScrollExtent,
        newPosition.maxScrollExtent,
      );
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}

class _ConversationHeader extends StatelessWidget {
  const _ConversationHeader(
    this.chat, {
    required this.online,
    required this.onOpenProfile,
    required this.onRefresh,
    required this.refreshing,
    this.loadMedia,
  });

  final PreviewChat chat;
  final bool online;
  final VoidCallback? onOpenProfile;
  final VoidCallback? onRefresh;
  final bool refreshing;
  final Future<Uri> Function(String)? loadMedia;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 0, 14, 12),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: colors[VibicColor.chatDivider]),
        ),
      ),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 40,
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: 'Назад',
              onPressed: () => Navigator.of(context).pop(),
              icon: const AssetIcon('conversation-back', 40),
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: InkWell(
              onTap: onOpenProfile,
              borderRadius: BorderRadius.circular(20),
              child: Row(
                children: [
                  ChatAvatar(chat, size: 43, loadMedia: loadMedia),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          chat.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: colors[VibicColor.text],
                          ),
                        ),
                        if (online)
                          Text(
                            'в сети',
                            style: TextStyle(
                              color: colors[VibicColor.online],
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Меню чата',
            enabled: onRefresh != null && !refreshing,
            padding: EdgeInsets.zero,
            onSelected: (_) => onRefresh?.call(),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'refresh',
                child: Text('Обновить переписку'),
              ),
            ],
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors[VibicColor.chatMenu],
                shape: BoxShape.circle,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var dot = 0; dot < 3; dot++) ...[
                    if (dot > 0) const SizedBox(height: 3.8),
                    Container(
                      width: 3.2,
                      height: 3.2,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors[VibicColor.newChatText],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.onSend,
    required this.onTyping,
    required this.onStartRecording,
    required this.recorder,
    required this.allowVideo,
    required this.sending,
  });
  static const fontSize = 16.0;

  final TextEditingController controller;
  final ValueChanged<String> onTyping;
  final VoidCallback onSend;
  final void Function(MessageType, {required bool handsFree}) onStartRecording;
  final ChatRecorder recorder;
  final bool allowVideo;
  final bool sending;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors[VibicColor.composer].withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(25),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(7, 2, 9, 2),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors[VibicColor.attachmentButton],
                shape: BoxShape.circle,
              ),
              child: const _PreviewIcon(
                label: 'Вложение',
                size: 36,
                icon: AssetIcon('attach', 20),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: controller,
                readOnly: sending,
                onChanged: onTyping,
                textInputAction: TextInputAction.send,
                onEditingComplete: sending ? null : onSend,
                style: const TextStyle(fontSize: fontSize, height: 1.25),
                decoration: InputDecoration(
                  hintText: 'Сообщение',
                  hintStyle: TextStyle(color: colors[VibicColor.emojiIcon]),
                  isCollapsed: true,
                  border: InputBorder.none,
                ),
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, child) {
                if (value.text.trim().isNotEmpty) {
                  return IconButton(
                    tooltip: 'Отправить',
                    onPressed: sending ? null : onSend,
                    icon: Icon(
                      Icons.send_rounded,
                      color: colors[VibicColor.accent],
                    ),
                  );
                }
                return Row(
                  children: [
                    const _PreviewIcon(
                      label: 'Эмодзи',
                      icon: AssetIcon('smile', 22),
                    ),
                    if (allowVideo && !sending)
                      _recordButton(
                        context,
                        MessageType.videoNote,
                        'Записать видеосообщение',
                        'camera',
                      )
                    else
                      const _PreviewIcon(
                        label: 'Видеосообщение',
                        icon: AssetIcon('camera', 22),
                      ),
                    if (!sending)
                      _recordButton(
                        context,
                        MessageType.voice,
                        'Записать голосовое сообщение',
                        'mic',
                      )
                    else
                      const _PreviewIcon(
                        label: 'Голосовое сообщение',
                        icon: AssetIcon('mic', 22),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _recordButton(
    BuildContext context,
    MessageType type,
    String label,
    String icon,
  ) => RecordingGestureButton(
    label: label,
    icon: icon,
    onHold: () => onStartRecording(type, handsFree: false),
    onDrag: recorder.drag,
    onRelease: recorder.release,
    onCancel: recorder.cancelHold,
    onHandsFree: () => onStartRecording(type, handsFree: true),
    onHint: () {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Удерживай кнопку для записи'),
            duration: Duration(seconds: 2),
          ),
        );
    },
  );
}

class _PreviewIcon extends StatelessWidget {
  const _PreviewIcon({required this.label, required this.icon, this.size = 42});

  final String label;
  final Widget icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: false,
      label: label,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: Center(child: icon),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble(
    this.message, {
    required this.onActions,
    required this.receipt,
    required this.playback,
    required this.onOpenPhoto,
    this.photos,
  });
  final Widget? receipt;
  final VoidCallback onActions;
  final ChatPlayback playback;
  final VoidCallback onOpenPhoto;
  final PhotoLoader? photos;

  final PreviewMessage message;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final compactOutgoing = message.outgoing && message.bubbleWidth == null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final bubble = switch (message.type) {
          MessageType.photo => SizedBox(
            width: math.min(250, constraints.maxWidth),
            child: _PhotoMessage(
              message,
              onTap: onOpenPhoto,
              receipt: receipt,
              photos: photos,
            ),
          ),
          MessageType.voice => SizedBox(
            width: math.min(229, constraints.maxWidth),
            child: _VoiceMessage(message, playback, receipt),
          ),
          MessageType.videoNote => SizedBox(
            width: math.min(226, constraints.maxWidth),
            child: VideoNoteBubble(
              message: message,
              playback: playback,
              receipt: receipt,
            ),
          ),
          MessageType.text => Container(
            width: message.bubbleWidth,
            constraints: BoxConstraints(
              maxWidth: math.min(
                message.outgoing ? 270 : 257,
                constraints.maxWidth,
              ),
            ),
            padding: compactOutgoing
                ? const EdgeInsets.fromLTRB(11, 11, 11, 9)
                : const EdgeInsets.fromLTRB(14, 11, 9, 7),
            decoration: BoxDecoration(
              color: message.outgoing
                  ? colors[VibicColor.outgoingBubble]
                  : colors[VibicColor.surface],
              borderRadius: BorderRadius.circular(compactOutgoing ? 20 : 18),
            ),
            child: IntrinsicWidth(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message.content,
                    style: TextStyle(
                      color: message.outgoing
                          ? colors[VibicColor.onOutgoingBubble]
                          : colors[VibicColor.text],
                      fontSize: 15,
                      height: 1.36,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      _Timestamp(message.time, outgoing: message.outgoing),
                      ?receipt,
                    ],
                  ),
                ],
              ),
            ),
          ),
        };
        return Align(
          alignment: message.outgoing
              ? Alignment.centerRight
              : Alignment.centerLeft,
          child: GestureDetector(
            onLongPress: message.canForward ? onActions : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (message.forwardedFrom != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
                    child: Text(
                      'Переслано · ${message.forwardedFrom}',
                      style: TextStyle(
                        color: colors[VibicColor.onSelected],
                        fontSize: 13,
                      ),
                    ),
                  ),
                bubble,
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Timestamp extends StatelessWidget {
  const _Timestamp(this.time, {this.outgoing = false, this.onPhoto = false});

  final String time;
  final bool outgoing;
  final bool onPhoto;

  @override
  Widget build(BuildContext context) {
    final role = onPhoto
        ? VibicColor.onPhotoTimestamp
        : outgoing
        ? VibicColor.onOutgoingTimestamp
        : VibicColor.mutedText;
    return Text(
      time,
      style: TextStyle(fontSize: 10, color: VibicPalette.of(context)[role]),
    );
  }
}

class _PhotoMessage extends StatelessWidget {
  const _PhotoMessage(
    this.message, {
    required this.onTap,
    this.photos,
    this.receipt,
  });
  final Widget? receipt;

  final PreviewMessage message;
  final VoidCallback onTap;
  final PhotoLoader? photos;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final image = 'assets/${message.content}';
    return AspectRatio(
      aspectRatio: 250 / 155,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onTap: onTap,
              child: message.mediaId == null || photos == null
                  ? Image.asset(
                      image,
                      fit: BoxFit.cover,
                      semanticLabel: 'Фото из переписки',
                    )
                  : ChatPhoto(
                      id: message.mediaId!,
                      loader: photos!,
                      fit: BoxFit.cover,
                      semanticLabel: 'Фото из переписки',
                      fallback: ColoredBox(
                        color: colors[VibicColor.surface],
                        child: const Center(child: Icon(Icons.image_outlined)),
                      ),
                    ),
            ),
            Positioned(
              bottom: 5,
              right: 6,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors[VibicColor.photoTimestamp],
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Timestamp(message.time, onPhoto: true),
                      ?receipt,
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VoiceMessage extends StatelessWidget {
  const _VoiceMessage(this.message, this.playback, this.receipt);
  final Widget? receipt;

  final PreviewMessage message;
  final ChatPlayback playback;
  static const _bars = [
    9.0,
    17.0,
    24.0,
    12.0,
    7.0,
    20.0,
    28.0,
    16.0,
    10.0,
    21.0,
    16.0,
    6.0,
    18.0,
    26.0,
    11.0,
    8.0,
    19.0,
    15.0,
    10.0,
    22.0,
    16.0,
    7.0,
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: playback,
    builder: (context, _) => _buildBubble(context),
  );

  Widget _buildBubble(BuildContext context) {
    final colors = VibicPalette.of(context);
    final hasAudio = message.mediaPath != null || message.mediaId != null;
    final active = identical(message, playback.active);
    final playing = active && playback.playing;
    final bars = message.waveform.isEmpty
        ? _bars
        : message.waveform.map((sample) => sample * 28).toList();
    final played = hasAudio
        ? (active ? (playback.progress * bars.length).round() : 0)
        : 8;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors[VibicColor.surface],
        borderRadius: BorderRadius.circular(19),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors[VibicColor.outgoingBubble],
                shape: BoxShape.circle,
              ),
              child: hasAudio
                  ? SizedBox.square(
                      dimension: 35,
                      child: IconButton(
                        tooltip: playing
                            ? 'Пауза голосового сообщения'
                            : 'Воспроизвести голосовое сообщение',
                        onPressed: () => playback.toggle(message),
                        padding: EdgeInsets.zero,
                        icon: playing
                            ? const Icon(Icons.pause_rounded, size: 18)
                            : const AssetIcon('play', 15),
                      ),
                    )
                  : const _PreviewIcon(
                      label: 'Голосовое сообщение из примера',
                      size: 35,
                      icon: AssetIcon('play', 15),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 28,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        children: [
                          for (var index = 0; index < bars.length; index++)
                            Container(
                              margin: const EdgeInsets.only(right: 2),
                              width: 3,
                              height: bars[index],
                              decoration: BoxDecoration(
                                color: index < played
                                    ? colors[VibicColor.wavePlayed]
                                    : colors[VibicColor.waveIdle],
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  _Timestamp(switch (message.duration) {
                    final duration? =>
                      '${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}',
                    null => message.content,
                  }),
                ],
              ),
            ),
            Align(
              alignment: Alignment.bottomRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 28),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [_Timestamp(message.time), ?receipt],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
