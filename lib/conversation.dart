import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'demo_chats.dart';
import 'theme.dart';

enum _MessageAction { forward, togglePin }

class ConversationScreen extends StatefulWidget {
  const ConversationScreen({
    required this.chat,
    required this.sent,
    required this.onSend,
    required this.onForward,
    required this.pinnedIndices,
    super.key,
  });

  final PreviewChat chat;
  final List<PreviewMessage> sent;
  final ValueChanged<PreviewMessage> onSend;
  final ValueChanged<PreviewMessage> onForward;
  // Preview histories are append-only for the duration of a session.
  final List<int> pinnedIndices;

  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<ConversationScreen> {
  int _shownPin = 0;
  final _draft = TextEditingController();
  final _scroll = ScrollController();
  late final List<PreviewMessage> _messages = [
    if (widget.chat.messages.isEmpty && widget.chat.preview.isNotEmpty)
      PreviewMessage(widget.chat.preview, widget.chat.time),
    ...widget.chat.messages,
    ...widget.sent,
  ];

  @override
  void initState() {
    super.initState();
    if (widget.pinnedIndices.isNotEmpty)
      _shownPin = widget.pinnedIndices.length - 1;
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
      widget.onForward(_messages[index]);
    } else {
      _togglePin(index);
    }
  }

  void _send() {
    final text = _draft.text.trim();
    if (text.isEmpty) return;
    final now = TimeOfDay.now();
    final hours = now.hour.toString().padLeft(2, '0');
    final minutes = now.minute.toString().padLeft(2, '0');
    final message = PreviewMessage(text, '$hours:$minutes', outgoing: true);
    setState(() => _messages.add(message));
    widget.onSend(message);
    _draft.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToLatest());
  }

  @override
  void dispose() {
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final closedBottom =
        math.max(24.0, MediaQuery.viewPaddingOf(context).bottom) + 13;
    final composerHeight = math.max(
      52.0,
      MediaQuery.textScalerOf(context).scale(_Composer.fontSize) * 1.25 + 12,
    );
    return ScreenFrame(
      minimum: const EdgeInsets.only(top: 45),
      insetBottom: false,
      resizeForKeyboard: false,
      child: Column(
        children: [
          _ConversationHeader(widget.chat),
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
              tween: Tween(end: keyboardInset),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 55),
              curve: Curves.easeOutCubic,
              child: RepaintBoundary(
                child: _Composer(controller: _draft, onSend: _send),
              ),
              builder: (context, animatedInset, composer) {
                const clearance = 16.0;
                // Follow large system changes promptly. Smooth the last few
                // pixels without letting the composer fall behind the keyboard.
                final inset = animatedInset
                    .clamp(
                      math.max(0.0, keyboardInset - clearance),
                      keyboardInset + clearance,
                    )
                    .toDouble();
                final composerBottom = math.max(
                  clearance,
                  closedBottom - inset,
                );
                return Padding(
                  padding: EdgeInsets.only(bottom: inset),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _history(colors, composerBottom + composerHeight),
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: composerBottom,
                        height: composerHeight,
                        child: composer!,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _history(VibicPalette colors, double composerInset) {
    return ListView(
      controller: _scroll,
      reverse: true,
      physics: const _HistoryScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
      padding: EdgeInsets.fromLTRB(16, 23, 16, 10 + composerInset),
      children: [
        for (var index = _messages.length - 1; index >= 0; index--)
          Padding(
            padding: EdgeInsets.only(bottom: _messageSpacing(index)),
            child: _MessageBubble(
              _messages[index],
              onActions: () => _actions(index),
            ),
          ),
        const SizedBox(height: 48),
        Center(
          child: Text(
            'Сегодня, 19 ноября',
            style: TextStyle(fontSize: 12, color: colors[VibicColor.mutedText]),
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
  const _ConversationHeader(this.chat);

  final PreviewChat chat;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 14),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Назад',
            onPressed: () => Navigator.of(context).pop(),
            icon: const AssetIcon('chevronleft', 26),
          ),
          ChatAvatar(chat, size: 43),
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
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors[VibicColor.chatMenu],
              shape: BoxShape.circle,
            ),
            child: const _PreviewIcon(
              label: 'Меню чата',
              icon: Icon(Icons.more_vert, size: 21),
              size: 40,
            ),
          ),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({required this.controller, required this.onSend});
  static const fontSize = 16.0;

  final TextEditingController controller;
  final VoidCallback onSend;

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
                textInputAction: TextInputAction.send,
                onEditingComplete: onSend,
                style: const TextStyle(fontSize: fontSize, height: 1.25),
                decoration: InputDecoration(
                  hintText: 'Сообщение',
                  hintStyle: TextStyle(color: colors[VibicColor.secondaryText]),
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
                    onPressed: onSend,
                    icon: Icon(
                      Icons.send_rounded,
                      color: colors[VibicColor.accent],
                    ),
                  );
                }
                return const Row(
                  children: [
                    _PreviewIcon(label: 'Эмодзи', icon: AssetIcon('smile', 22)),
                    _PreviewIcon(
                      label: 'Камера',
                      icon: AssetIcon('camera', 22),
                    ),
                    _PreviewIcon(label: 'Микрофон', icon: AssetIcon('mic', 22)),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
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
  const _MessageBubble(this.message, {required this.onActions});
  final VoidCallback onActions;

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
            child: _PhotoMessage(message),
          ),
          MessageType.voice => SizedBox(
            width: math.min(229, constraints.maxWidth),
            child: _VoiceMessage(message),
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
  const _PhotoMessage(this.message);

  final PreviewMessage message;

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
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) =>
                    Dialog(child: InteractiveViewer(child: Image.asset(image))),
              ),
              child: Image.asset(
                image,
                fit: BoxFit.cover,
                semanticLabel: 'Фото из переписки',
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
  const _VoiceMessage(this.message);

  final PreviewMessage message;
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
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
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
              child: const _PreviewIcon(
                label: 'Воспроизвести голосовое сообщение',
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
                          for (var index = 0; index < _bars.length; index++)
                            Container(
                              margin: const EdgeInsets.only(right: 2),
                              width: 3,
                              height: _bars[index],
                              decoration: BoxDecoration(
                                color: index < 8
                                    ? colors[VibicColor.wavePlayed]
                                    : colors[VibicColor.waveIdle],
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  _Timestamp(message.content),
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
