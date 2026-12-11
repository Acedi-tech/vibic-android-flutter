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
  composeAction(Color(0xff8150c6)),
  navigationShadow(Color(0x33080411)),
  profileAvatar(Color(0xff68527a)),
  online(Color(0xff85d5ba)),
  chatMenu(Color(0xff232027)),
  chatDivider(Color(0x803b3640)),
  recordingAction(Color(0xff7c4cbe)),
  recordingDot(Color(0xffd65375)),
  recordingWaveTray(Color(0xff25212d)),
  profileTab(Color(0xff41304f)),
  profileItemIcon(Color(0xff302c36)),
  composer(Color(0xff29262e)),
  attachmentButton(Color(0xff403649)),
  photoTimestamp(Color(0xff2f3439)),
  photoViewerBackground(Color(0xff100f12)),
  photoViewerButton(Color(0xff232028)),
  photoViewerSubtitle(Color(0xffbab4c1)),
  onPhotoTimestamp(Color(0xffead3ff)),
  wavePlayed(Color(0xffa879ff)),
  waveIdle(Color(0xff928b99)),
  loginTitle(Color(0xffc79af9)),
  loginSurface(Color(0xff242127)),
  loginSecondary(Color(0xffb9b0c2)),
  loginAction(Color(0xff8550d1)),
  onLoginAction(Color(0xfff8f5fa)),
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
  emojiIcon(Color(0xffbbb2c1)),
  newChatText(Color(0xfff8f6fc)),
  newChatSecondaryText(Color(0xffb4acbd)),
  newChatSearch(Color(0xff242227)),
  newChatOnline(Color(0xff81d4ad)),
  newChatBackIcon(Color(0xfff8f5fa)),
  communityCard(Color(0xff312639)),
  communityIconBackground(Color(0xff59406a)),
  communityAccent(Color(0xffd1a6fa)),
  vibeCard(Color(0xff272837)),
  vibeIconBackground(Color(0xff41425d)),
  vibeAccent(Color(0xffbdbbf7));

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
  const AssetIcon(this.name, this.size, {this.tint, super.key});

  final String name;
  final double size;
  final Color? tint;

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
    'new-chat-back': VibicColor.newChatBackIcon,
    'new-chat-back-background': VibicColor.chatMenu,
    'new-chat-search': VibicColor.newChatSecondaryText,
    'new-chat-users': VibicColor.communityAccent,
    'new-chat-community-arrow': VibicColor.communityAccent,
    'new-chat-megaphone': VibicColor.vibeAccent,
    'new-chat-vibe-arrow': VibicColor.vibeAccent,
  };

  @override
  Widget build(BuildContext context) {
    final role = _colors[name];
    final color =
        tint ?? (role == null ? null : VibicPalette.of(context)[role]);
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
  const ScreenFrame({
    required this.child,
    this.minimum = const EdgeInsets.only(top: 45, bottom: 24),
    this.insetBottom = true,
    this.resizeForKeyboard = true,
    super.key,
  });

  final Widget child;
  final EdgeInsets minimum;
  final bool insetBottom;
  final bool resizeForKeyboard;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: resizeForKeyboard,
      body: SafeArea(
        bottom: insetBottom,
        minimum: minimum,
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
  const ChatAvatar(
    this.chat, {
    this.size = 48,
    this.image,
    this.loadMedia,
    this.initials,
    super.key,
  });

  final PreviewChat chat;
  final double size;
  final String? image;
  final Future<Uri> Function(String)? loadMedia;
  final String? initials;

  @override
  Widget build(BuildContext context) {
    final avatar = image ?? chat.image;
    final fallback = Text(
      initials ?? chat.initials ?? '',
      style: TextStyle(
        color: chat.initialsColor,
        fontSize: initials == null ? 20 : 16,
        fontWeight: initials == null ? FontWeight.w700 : FontWeight.w600,
      ),
    );
    if (chat.avatarId case final id?
        when initials == null && loadMedia != null) {
      return SizedBox.square(
        dimension: size,
        child: ClipOval(
          child: ColoredBox(
            color: chat.avatarColor,
            child: ServerImage(
              id: id,
              loadMedia: loadMedia!,
              fit: BoxFit.cover,
              fallback: Center(child: fallback),
            ),
          ),
        ),
      );
    }
    return CircleAvatar(
      radius: size / 2,
      backgroundImage: avatar == null || initials != null
          ? null
          : AssetImage('assets/$avatar'),
      backgroundColor: initials != null && chat.type == ChatType.personal
          ? VibicPalette.of(context)[VibicColor.profileAvatar]
          : chat.avatarColor,
      child: avatar == null || initials != null ? fallback : null,
    );
  }
}

class ServerImage extends StatefulWidget {
  const ServerImage({
    required this.id,
    required this.loadMedia,
    required this.fit,
    required this.fallback,
    this.semanticLabel,
    super.key,
  });

  final String id;
  final Future<Uri> Function(String) loadMedia;
  final BoxFit fit;
  final Widget fallback;
  final String? semanticLabel;

  @override
  State<ServerImage> createState() => _ServerImageState();
}

class _ServerImageState extends State<ServerImage> {
  late Future<Uri> _link = widget.loadMedia(widget.id);

  @override
  void didUpdateWidget(ServerImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.loadMedia != widget.loadMedia) {
      _link = widget.loadMedia(widget.id);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uri>(
    future: _link,
    builder: (context, snapshot) {
      final url = snapshot.data;
      if (url == null) return widget.fallback;
      return Image.network(
        url.toString(),
        fit: widget.fit,
        semanticLabel: widget.semanticLabel,
        errorBuilder: (context, error, stack) => widget.fallback,
      );
    },
  );
}
