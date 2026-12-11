import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'chat_api.dart';
import 'chat_playback.dart';
import 'chat_recording.dart';
import 'contact_profile.dart';
import 'demo_chats.dart';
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
  final _messageKeys = <Object, GlobalKey>{};
  bool _loadingHistory = false;
  bool _hasOlder = false;
  bool _sending = false;
  late bool _muted = widget.api == null
      ? _contactPreferences.muted
      : widget.chat.muted;
  String? _historyError;
  String? _pendingText;
  String? _pendingId;
  late final _contactPreferences =
      widget.contactPreferences ?? PreviewContactPreferences();
  late final _recorder = ChatRecorder(onSend: _append, onError: _showError);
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
    _lifecycle = AppLifecycleListener(
      onPause: () {
        unawaited(_recorder.finish(send: false));
        unawaited(_playback.pause());
      },
    );
    if (widget.pinnedIndices.isNotEmpty)
      _shownPin = widget.pinnedIndices.length - 1;
    if (widget.api != null) _loadHistory();
  }

  Future<void> _loadHistory({bool older = false}) async {
    if (_loadingHistory || _sending) return;
    final before = older ? _messages.firstOrNull?.serverSeq : null;
    setState(() {
      _loadingHistory = true;
      _historyError = null;
    });
    try {
      final page = await widget.api!.history(
        widget.chat.serverId!,
        before: before,
        readByOthers: widget.chat.readByOthers,
      );
      if (!mounted) return;
      setState(() {
        _hasOlder = page.hasOlder;
        if (older) {
          _messages.insertAll(0, page.messages);
        } else {
          _messages
            ..clear()
            ..addAll(page.messages);
          _messageKeys.removeWhere(
            (key, _) => !_messages.any((message) => message.serverId == key),
          );
        }
      });
    } on VibicProblem catch (error) {
      if (!mounted) return;
      if (_messages.isEmpty) {
        setState(() => _historyError = error.message);
      } else {
        _showError(error.message);
      }
    } finally {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  void _scrollToLatest() {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.hasContentDimensions &&
        position.pixels != position.minScrollExtent) {
      if (MediaQuery.disableAnimationsOf(context)) {
        position.jumpTo(position.minScrollExtent);
        return;
      }
      position.animateTo(
        position.minScrollExtent,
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
      widget.onForward(message);
    } else {
      _togglePin(index);
    }
  }

  void _send() {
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
    if (_sending || _loadingHistory) return;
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
      if (!mounted) return;
      if (!_messages.any((previous) => previous.serverId == message.serverId)) {
        _append(message);
      }
      _draft.clear();
      _pendingText = null;
      _pendingId = null;
    } on VibicProblem catch (error) {
      _showError(error.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _append(PreviewMessage message) {
    if (!mounted) return;
    setState(() => _messages.add(message));
    widget.onSend(message);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToLatest());
  }

  void _showError(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _startRecording(MessageType type, {required bool handsFree}) {
    FocusScope.of(context).unfocus();
    unawaited(_playback.pause());
    unawaited(_recorder.start(type, handsFree: handsFree));
  }

  void _openProfile() {
    FocusScope.of(context).unfocus();
    unawaited(_playback.pause());
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ContactProfileScreen(
          chat: widget.chat,
          messages: List.unmodifiable(_messages),
          contactAdded: _contactPreferences.added,
          muted: _muted,
          loadMedia: widget.api?.mediaUrl,
          onContactChanged: widget.api == null
              ? (value) => _contactPreferences.added = value
              : null,
          onMuteChanged: (value) async {
            await widget.api?.setMuted(widget.chat.serverId!, value);
            _muted = value;
            _contactPreferences.muted = value;
          },
          onFindMessage: (index) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => unawaited(_showMessage(index)),
            );
          },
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
          loadMedia: widget.api?.mediaUrl,
          author:
              message.forwardedFrom ??
              (message.outgoing ? 'Вы' : widget.chat.name),
          time: message.createdAt == null
              ? 'Сегодня, ${message.time}'
              : '${_dateLabel(message.createdAt!)}, ${message.time}',
          canForward: true,
        ),
      ),
    );
    if (mounted && forward == true) widget.onForward(message);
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
    _lifecycle.dispose();
    _recorder.dispose();
    _playback.dispose();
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
    final colors = VibicPalette.of(context);
    final server = widget.api;
    final canSend = widget.chat.canSend;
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
              onSend: _send,
              onStartRecording: _startRecording,
              recorder: _recorder,
              textOnly: server != null,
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
                child: _ConversationHeader(
                  widget.chat,
                  onOpenProfile: widget.chat.type == ChatType.personal
                      ? _openProfile
                      : null,
                  onRefresh: server == null ? null : _loadHistory,
                  refreshing: _loadingHistory || _sending,
                  loadMedia: server?.mediaUrl,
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
    return ListView(
      controller: _scroll,
      reverse: true,
      physics: const _HistoryScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
      padding: EdgeInsets.fromLTRB(16, 23, 16, 10 + composerInset),
      children: [
        for (var index = _messages.length - 1; index >= 0; index--) ...[
          Padding(
            key: _messageKeys.putIfAbsent(
              _messages[index].serverId ?? index,
              GlobalKey.new,
            ),
            padding: EdgeInsets.only(bottom: _messageSpacing(index)),
            child: _MessageBubble(
              _messages[index],
              onActions: () => _actions(index),
              playback: _playback,
              onOpenPhoto: () => _openPhoto(_messages[index]),
              loadMedia: widget.api?.mediaUrl,
            ),
          ),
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
        ],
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
              style: TextStyle(
                fontSize: 12,
                color: colors[VibicColor.mutedText],
              ),
            ),
          ),
      ],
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
    required this.onOpenProfile,
    required this.onRefresh,
    required this.refreshing,
    this.loadMedia,
  });

  final PreviewChat chat;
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
                        if (chat.online)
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
    required this.onStartRecording,
    required this.recorder,
    required this.textOnly,
    required this.sending,
  });
  static const fontSize = 16.0;

  final TextEditingController controller;
  final VoidCallback onSend;
  final void Function(MessageType, {required bool handsFree}) onStartRecording;
  final ChatRecorder recorder;
  final bool textOnly;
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
                    if (textOnly) ...[
                      const _PreviewIcon(
                        label: 'Видеосообщение',
                        icon: AssetIcon('camera', 22),
                      ),
                      const _PreviewIcon(
                        label: 'Голосовое сообщение',
                        icon: AssetIcon('mic', 22),
                      ),
                    ] else ...[
                      _recordButton(
                        context,
                        MessageType.videoNote,
                        'Записать видеосообщение',
                        'camera',
                      ),
                      _recordButton(
                        context,
                        MessageType.voice,
                        'Записать голосовое сообщение',
                        'mic',
                      ),
                    ],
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
    required this.playback,
    required this.onOpenPhoto,
    this.loadMedia,
  });
  final VoidCallback onActions;
  final ChatPlayback playback;
  final VoidCallback onOpenPhoto;
  final Future<Uri> Function(String)? loadMedia;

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
              loadMedia: loadMedia,
            ),
          ),
          MessageType.voice => SizedBox(
            width: math.min(229, constraints.maxWidth),
            child: _VoiceMessage(message, playback),
          ),
          MessageType.videoNote => SizedBox(
            width: math.min(226, constraints.maxWidth),
            child: VideoNoteBubble(message: message, playback: playback),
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
                      if (message.read) ...[
                        const SizedBox(width: 4),
                        Semantics(
                          label: 'Прочитано',
                          child: const AssetIcon('checkcheck', 14),
                        ),
                      ],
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
            onLongPress: onActions,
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
  const _PhotoMessage(this.message, {required this.onTap, this.loadMedia});

  final PreviewMessage message;
  final VoidCallback onTap;
  final Future<Uri> Function(String)? loadMedia;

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
              child: message.mediaId == null || loadMedia == null
                  ? Image.asset(
                      image,
                      fit: BoxFit.cover,
                      semanticLabel: 'Фото из переписки',
                    )
                  : ServerImage(
                      id: message.mediaId!,
                      loadMedia: loadMedia!,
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
                  child: _Timestamp(message.time, onPhoto: true),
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
  const _VoiceMessage(this.message, this.playback);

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
                child: _Timestamp(message.time),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
