import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'demo_chats.dart';

enum VibicColor {
  background(Color(0xff141315)),
  surface(Color(0xff222124)),
  navigation(Color(0xff2a272e)),
  text(Color(0xfff9f7fa)),
  secondaryText(Color(0xffb6afbd)),
  mutedText(Color(0xffa29aa9)),
  accent(Color(0xffcba5ff)),
  selectedFilter(Color(0xff3e2b52)),
  onSelected(Color(0xffead3ff)),
  unreadBadge(Color(0xff443151)),
  outgoingBubble(Color(0xff7742c9)),
  onOutgoingBubble(Color(0xfff9f7fa)),
  onOutgoingTimestamp(Color(0xffead3ff)),
  composeAction(Color(0xff8650d6)),
  navigationShadow(Color(0x33080411)),
  profileAvatar(Color(0xff68527a)),
  online(Color(0xff85d5ba)),
  chatMenu(Color(0xff232027)),
  composer(Color(0xff29262e)),
  attachmentButton(Color(0xff403649)),
  photoTimestamp(Color(0xff2f3439)),
  onPhotoTimestamp(Color(0xffead3ff)),
  wavePlayed(Color(0xffa879ff)),
  waveIdle(Color(0xff928b99)),
  loginTitle(Color(0xffc79af9)),
  loginAction(Color(0xff8550d1)),
  onLoginAction(Colors.white),
  codeOutline(Color(0xff463d50)),
  error(Colors.redAccent),
  attachmentIcon(Color(0xffcda6ff)),
  selectedNavigationIcon(Color(0xffc6a1ff)),
  readIcon(Color(0xffe7d9f8)),
  backIcon(Color(0xfff9f7fa)),
  navigationIcon(Color(0xffaba3b2)),
  pinIcon(Color(0xffbba5cc)),
  playIcon(Color(0xfff9f7fa)),
  composeIcon(Colors.white),
  searchIcon(Color(0xffb1aab7)),
  emojiIcon(Color(0xffbbb2c1));

  const VibicColor(this.dark);

  final Color dark;
}

class VibicPalette extends ThemeExtension<VibicPalette> {
  const VibicPalette.dark() : _overrides = const {};

  VibicPalette(Map<VibicColor, Color> overrides)
    : _overrides = Map.unmodifiable(overrides);

  final Map<VibicColor, Color> _overrides;

  static VibicPalette of(BuildContext context) =>
      Theme.of(context).extension<VibicPalette>() ?? const VibicPalette.dark();

  Color operator [](VibicColor role) => _overrides[role] ?? role.dark;

  @override
  VibicPalette copyWith({Map<VibicColor, Color>? overrides}) =>
      overrides == null ? this : VibicPalette({..._overrides, ...overrides});

  @override
  VibicPalette lerp(VibicPalette? other, double t) {
    if (other == null || identical(this, other)) return this;
    final roles = {..._overrides.keys, ...other._overrides.keys};
    return VibicPalette({
      for (final role in roles) role: Color.lerp(this[role], other[role], t)!,
    });
  }
}

ThemeData vibicTheme({
  required Brightness brightness,
  required VibicPalette palette,
}) {
  final primary = palette[VibicColor.accent];
  final scheme = brightness == Brightness.dark
      ? ColorScheme.dark(primary: primary)
      : ColorScheme.light(primary: primary);

  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: palette[VibicColor.background],
    fontFamily: 'Inter',
    extensions: [palette],
  );
}

class AssetIcon extends StatelessWidget {
  const AssetIcon(this.name, this.size, {super.key});

  final String name;
  final double size;

  static const _colors = {
    'attach': VibicColor.attachmentIcon,
    'camera': VibicColor.attachmentIcon,
    'chat': VibicColor.selectedNavigationIcon,
    'checkcheck': VibicColor.readIcon,
    'chevronleft': VibicColor.backIcon,
    'megaphone': VibicColor.navigationIcon,
    'mic': VibicColor.attachmentIcon,
    'pin': VibicColor.pinIcon,
    'play': VibicColor.playIcon,
    'plus': VibicColor.composeIcon,
    'search': VibicColor.searchIcon,
    'smile': VibicColor.emojiIcon,
  };

  @override
  Widget build(BuildContext context) {
    final role = _colors[name];
    final color = role == null ? null : VibicPalette.of(context)[role];
    return SvgPicture.asset(
      'assets/$name.svg',
      width: size,
      height: size,
      excludeFromSemantics: true,
      colorFilter: color == null
          ? null
          : ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}

class ScreenFrame extends StatelessWidget {
  const ScreenFrame({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        minimum: const EdgeInsets.only(top: 45, bottom: 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: child,
          ),
        ),
      ),
    );
  }
}

class ChatAvatar extends StatelessWidget {
  const ChatAvatar(this.chat, {this.size = 51, super.key});

  final PreviewChat chat;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CircleAvatar(
      radius: size / 2,
      backgroundImage: chat.image == null
          ? null
          : AssetImage('assets/${chat.image}'),
      backgroundColor: chat.avatarColor,
      child: chat.image == null
          ? Text(
              chat.initials ?? '',
              style: TextStyle(
                color: chat.initialsColor,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            )
          : null,
    );
  }
}
