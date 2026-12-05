import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'demo_chats.dart';

abstract final class VibicColors {
  static const background = Color(0xff141315);
  static const surface = Color(0xff222124);
  static const navigation = Color(0xff2a272e);
  static const text = Color(0xfff9f7fa);
  static const secondary = Color(0xffb6afbd);
  static const muted = Color(0xffa29aa9);
  static const accent = Color(0xffcba5ff);
  static const selected = Color(0xff3e2b52);
  static const lavender = Color(0xffead3ff);
  static const badge = Color(0xff443151);
  static const bubble = Color(0xff7742c9);
}

class AssetIcon extends StatelessWidget {
  const AssetIcon(this.name, this.size, {super.key});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/$name.svg',
    width: size,
    height: size,
    excludeFromSemantics: true,
  );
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
