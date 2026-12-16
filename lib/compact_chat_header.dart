import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import 'demo_chats.dart';
import 'theme.dart';

/// Mobile 03 / Шапка чата 06. The tint extends behind the status bar.
class CompactChatHeader extends StatelessWidget {
  const CompactChatHeader({
    super.key,
    required this.chat,
    required this.online,
    required this.onOpenProfile,
    required this.onMenu,
    required this.muted,
    required this.canRefresh,
    required this.refreshing,
    required this.loadMedia,
  });

  static double height(BuildContext context) =>
      math.max(42.0, MediaQuery.paddingOf(context).top) + 48;

  final PreviewChat chat;
  final bool online, muted, canRefresh, refreshing;
  final VoidCallback? onOpenProfile;
  final ValueChanged<String>? onMenu;
  final Future<Uri> Function(String)? loadMedia;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = colors[VibicColor.text];
    final accent = colors[VibicColor.accent];
    PopupMenuItem<String> action(
      String value,
      String text,
      IconData icon, {
      bool enabled = true,
    }) => PopupMenuItem<String>(
      value: value,
      enabled: enabled,
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: enabled ? accent : colors[VibicColor.mutedText],
          ),
          const SizedBox(width: 10),
          Flexible(child: Text(text, style: const TextStyle(fontSize: 14))),
        ],
      ),
    );
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: dark
                  ? const [Color(0x9c302e42), Color(0x4d16151f)]
                  : const [Color(0x73f3eefb), Color(0x40fcf9ff)],
            ),
            border: Border(
              bottom: BorderSide(
                color: colors[VibicColor.chatDivider],
                width: .5,
              ),
            ),
          ),
          child: SafeArea(
            minimum: const EdgeInsets.only(top: 42),
            bottom: false,
            left: false,
            right: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: SizedBox(
                height: 48,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Назад',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        color: ink,
                        size: 20,
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: Semantics(
                          button: true,
                          label: online ? '${chat.name}, в сети' : chat.name,
                          excludeSemantics: true,
                          onTap: onOpenProfile,
                          child: InkWell(
                            onTap: onOpenProfile,
                            borderRadius: BorderRadius.circular(22),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      ChatAvatar(
                                        chat,
                                        size: 30,
                                        loadMedia: loadMedia,
                                      ),
                                      if (online)
                                        Positioned(
                                          bottom: 0,
                                          right: -2,
                                          child: DecoratedBox(
                                            key: const ValueKey('chat-online'),
                                            decoration: BoxDecoration(
                                              color:
                                                  colors[VibicColor.background],
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Padding(
                                              padding: const EdgeInsets.all(2),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  for (final h in [
                                                    5.0,
                                                    10.0,
                                                    7.0,
                                                  ])
                                                    Container(
                                                      margin:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: .7,
                                                          ),
                                                      width: 2,
                                                      height: h,
                                                      decoration: BoxDecoration(
                                                        color: accent,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              2,
                                                            ),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      chat.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: ink,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Меню чата',
                      enabled: onMenu != null,
                      position: PopupMenuPosition.under,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      color: dark ? colors[VibicColor.composer] : Colors.white,
                      surfaceTintColor: Colors.transparent,
                      onSelected: onMenu,
                      icon: Icon(
                        Icons.more_horiz_rounded,
                        color: ink,
                        size: 26,
                      ),
                      itemBuilder: (_) => [
                        if (!chat.isGuest)
                          action(
                            'sound',
                            muted
                                ? 'Включить уведомления'
                                : 'Выключить уведомления',
                            muted
                                ? Icons.notifications_outlined
                                : Icons.notifications_off_outlined,
                          ),
                        action('search', 'Поиск', Icons.search),
                        if (canRefresh)
                          action(
                            'refresh',
                            'Обновить переписку',
                            Icons.refresh,
                            enabled: !refreshing,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
