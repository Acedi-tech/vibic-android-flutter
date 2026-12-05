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
    this.scrollToLatest = false,
    super.key,
  });

  final PreviewChat chat;
  final List<PreviewMessage> sent;
  final ValueChanged<PreviewMessage> onSend;
  final ValueChanged<PreviewMessage> onForward;
  final bool scrollToLatest;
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
    if (widget.chat.messages.isEmpty)
      PreviewMessage(widget.chat.preview, widget.chat.time)
    else
      ...widget.chat.messages,
    ...widget.sent,
  ];

  @override
  void initState() {
    super.initState();
    if (widget.pinnedIndices.isNotEmpty)
      _shownPin = widget.pinnedIndices.length - 1;
    if (widget.scrollToLatest) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients)
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScreenFrame(
      child: Column(
        children: [
          _ConversationHeader(widget.chat),
          if (widget.pinnedIndices.isNotEmpty)
            ListTile(
              dense: true,
              tileColor: VibicColors.surface,
              leading: const AssetIcon('pin', 18),
              title: Text(
                widget.pinnedIndices.length == 1
                    ? 'Закреплённое сообщение'
                    : 'Закреплённые · ${_shownPin + 1} из ${widget.pinnedIndices.length}',
                style: const TextStyle(color: VibicColors.accent),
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
            child: ListView(
              controller: _scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 23, 16, 10),
              children: [
                const Center(
                  child: Text(
                    'Сегодня, 19 ноября',
                    style: TextStyle(fontSize: 12, color: VibicColors.muted),
                  ),
                ),
                const SizedBox(height: 48),
                for (var index = 0; index < _messages.length; index++)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom:
                          index + 1 < _messages.length &&
                              _messages[index + 1].type == MessageType.photo
                          ? 4
                          : 14,
                    ),
                    child: _MessageBubble(
                      _messages[index],
                      onActions: () => _actions(index),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 13),
            child: _Composer(controller: _draft, onSend: _send),
          ),
        ],
      ),
    );
  }
}

class _ConversationHeader extends StatelessWidget {
  const _ConversationHeader(this.chat);

  final PreviewChat chat;

  @override
  Widget build(BuildContext context) {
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
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: VibicColors.text,
                  ),
                ),
                if (chat.online)
                  const Text(
                    'в сети',
                    style: TextStyle(color: Color(0xff85d5ba), fontSize: 12),
                  ),
              ],
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              color: Color(0xff232027),
              shape: BoxShape.circle,
            ),
            child: _PreviewIcon(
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

  final TextEditingController controller;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xff29262e),
        borderRadius: BorderRadius.circular(25),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(7, 2, 9, 2),
        child: Row(
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                color: Color(0xff403649),
                shape: BoxShape.circle,
              ),
              child: _PreviewIcon(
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
                onSubmitted: (_) => onSend(),
                decoration: const InputDecoration(
                  hintText: 'Сообщение',
                  hintStyle: TextStyle(color: VibicColors.secondary),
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
                    icon: const Icon(
                      Icons.send_rounded,
                      color: VibicColors.accent,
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
            constraints: BoxConstraints(
              maxWidth: math.min(
                message.maxBubbleWidth ?? (message.outgoing ? 270 : 257),
                constraints.maxWidth,
              ),
            ),
            padding: const EdgeInsets.fromLTRB(14, 11, 9, 7),
            decoration: BoxDecoration(
              color: message.outgoing
                  ? VibicColors.bubble
                  : VibicColors.surface,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  message.content,
                  style: const TextStyle(
                    color: VibicColors.text,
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
                      style: const TextStyle(
                        color: VibicColors.lavender,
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
  const _Timestamp(this.time, {this.outgoing = false});

  final String time;
  final bool outgoing;

  @override
  Widget build(BuildContext context) => Text(
    time,
    style: TextStyle(
      fontSize: 10,
      color: outgoing ? VibicColors.lavender : VibicColors.muted,
    ),
  );
}

class _PhotoMessage extends StatelessWidget {
  const _PhotoMessage(this.message);

  final PreviewMessage message;

  @override
  Widget build(BuildContext context) {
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
                  color: const Color(0xff2f3439),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  child: _Timestamp(message.time, outgoing: true),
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
    return DecoratedBox(
      decoration: BoxDecoration(
        color: VibicColors.surface,
        borderRadius: BorderRadius.circular(19),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
        child: Row(
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                color: VibicColors.bubble,
                shape: BoxShape.circle,
              ),
              child: _PreviewIcon(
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
                                    ? const Color(0xffa879ff)
                                    : const Color(0xff928b99),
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
