import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'demo_chats.dart';

enum VibicColor {
  background(Color(0xff141315)),
  surface(Color(0xff222124)),
  skeleton(Color(0xff222124)),
  stateTitle(Color(0xfff8f5fa)),
  stateDescription(Color(0xffb9b0c2)),
  stateAction(Color(0xff8550d1)),
  onStateAction(Color(0xfff8f5fa)),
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

  const VibicPalette.light()
    : _overrides = const {
        VibicColor.background: Color(0xfffdfbfe),
        VibicColor.surface: Color(0xfff3ecf8),
        VibicColor.skeleton: Color(0xffe8def1),
        VibicColor.stateTitle: Color(0xff1f1528),
        VibicColor.stateDescription: Color(0xff6f6180),
        VibicColor.stateAction: Color(0xff694398),
        VibicColor.navigation: Color(0xfff1e8f7),
        VibicColor.text: Color(0xff1f1528),
        VibicColor.secondaryText: Color(0xff6f6180),
        VibicColor.mutedText: Color(0xff71657b),
        VibicColor.accent: Color(0xff694398),
        VibicColor.selectedFilter: Color(0xffe9daf5),
        VibicColor.onSelected: Color(0xff4d2f70),
        VibicColor.unreadBadge: Color(0xffe8def1),
        VibicColor.navigationShadow: Color(0x22725888),
        VibicColor.profileAvatar: Color(0xffe2cef5),
        VibicColor.online: Color(0xff247259),
        VibicColor.chatMenu: Color(0xfff1e8f7),
        VibicColor.chatDivider: Color(0x33461e6e),
        VibicColor.recordingWaveTray: Color(0xffeadff2),
        VibicColor.profileTab: Color(0xffe4d4f2),
        VibicColor.profileItemIcon: Color(0xffe9ddf4),
        VibicColor.composer: Color(0xfff1e8f7),
        VibicColor.attachmentButton: Color(0xffe7d8f3),
        VibicColor.loginTitle: Color(0xff694398),
        VibicColor.loginSurface: Color(0xfff3ecf8),
        VibicColor.loginSecondary: Color(0xff6f6180),
        VibicColor.codeOutline: Color(0xffb6a4c7),
        VibicColor.error: Color(0xffa02544),
        VibicColor.attachmentIcon: Color(0xff694398),
        VibicColor.selectedNavigationIcon: Color(0xff694398),
        VibicColor.backIcon: Color(0xff382746),
        VibicColor.navigationIcon: Color(0xff73617d),
        VibicColor.pinIcon: Color(0xff725783),
        VibicColor.searchIcon: Color(0xff6f6180),
        VibicColor.emojiIcon: Color(0xff6f6180),
        VibicColor.newChatText: Color(0xff1f1528),
        VibicColor.newChatSecondaryText: Color(0xff6f6180),
        VibicColor.newChatSearch: Color(0xfff3ecf8),
        VibicColor.newChatOnline: Color(0xff247259),
        VibicColor.newChatBackIcon: Color(0xff382746),
        VibicColor.communityCard: Color(0xfff1e4f5),
        VibicColor.communityIconBackground: Color(0xffe6d1f1),
        VibicColor.communityAccent: Color(0xff674283),
        VibicColor.vibeCard: Color(0xffeae8f8),
        VibicColor.vibeIconBackground: Color(0xffdad6f1),
        VibicColor.vibeAccent: Color(0xff58528a),
      };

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

class VibicAppearance extends InheritedWidget {
  const VibicAppearance({
    required this.mode,
    required this.onChanged,
    required super.child,
    super.key,
  });

  final ThemeMode mode;
  final ValueChanged<ThemeMode> onChanged;

  static VibicAppearance of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VibicAppearance>()!;

  @override
  bool updateShouldNotify(VibicAppearance oldWidget) => mode != oldWidget.mode;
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
    colorScheme: scheme.copyWith(
      secondary: primary,
      secondaryContainer: palette[VibicColor.selectedFilter],
      onSecondaryContainer: palette[VibicColor.onSelected],
    ),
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
    'record-camera-flip': VibicColor.text,
    'record-video-lock': VibicColor.accent,
    'record-video-pause': VibicColor.accent,
    'pin': VibicColor.pinIcon,
    'profile-back': VibicColor.backIcon,
    'profile-search': VibicColor.backIcon,
    'profile-chat': VibicColor.backIcon,
    'profile-bell': VibicColor.backIcon,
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
    final palette = VibicPalette.of(context);
    final lightAccent =
        (name.startsWith('account-') ||
            (name.startsWith('profile-') && role == null)) &&
        name != 'account-camera' &&
        Theme.of(context).brightness == Brightness.light;
    final color =
        tint ??
        (lightAccent
            ? palette[VibicColor.accent]
            : role == null
            ? null
            : palette[role]);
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
    this.insetTop = true,
    this.resizeForKeyboard = true,
    super.key,
  });

  final Widget child;
  final EdgeInsets minimum;
  final bool insetBottom;
  final bool insetTop;
  final bool resizeForKeyboard;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: resizeForKeyboard,
      body: SafeArea(
        top: insetTop,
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
        fontSize: size < 40
            ? size * .42
            : initials == null
            ? 20
            : 16,
        fontWeight: initials == null ? FontWeight.w700 : FontWeight.w600,
      ),
    );
    if (chat.localAvatar case final bytes?) {
      return CircleAvatar(
        radius: size / 2,
        backgroundImage: MemoryImage(bytes),
      );
    }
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
      if (snapshot.connectionState != ConnectionState.done || url == null) {
        return widget.fallback;
      }
      return Image.network(
        url.toString(),
        fit: widget.fit,
        semanticLabel: widget.semanticLabel,
        errorBuilder: (context, error, stack) => widget.fallback,
      );
    },
  );
}
