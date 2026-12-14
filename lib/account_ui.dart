import 'package:material_ui/material_ui.dart';

import 'theme.dart';

const accountDanger = Color(0xfff18fa0);

class AccountPage extends StatelessWidget {
  const AccountPage({
    required this.title,
    required this.child,
    this.footer,
    this.busy = false,
    super.key,
  });

  final String title;
  final Widget child;
  final Widget? footer;
  final bool busy;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: ScreenFrame(
      minimum: const EdgeInsets.only(top: 40, bottom: 24),
      child: Column(
        children: [
          SizedBox(
            height: 40,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 56),
                    child: Text(
                      title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: VibicPalette.of(context)[VibicColor.text],
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 12,
                  child: AccountIconButton(
                    label: 'Назад',
                    icon: 'account-back',
                    onPressed: busy ? null : () => Navigator.maybePop(context),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: child),
          if (footer case final button?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 27),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: button,
              ),
            ),
        ],
      ),
    ),
  );
}

class AccountIconButton extends StatelessWidget {
  const AccountIconButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    super.key,
  });

  final String label;
  final String icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 40,
    child: IconButton(
      padding: EdgeInsets.zero,
      tooltip: label,
      style: IconButton.styleFrom(
        backgroundColor: VibicPalette.of(context)[VibicColor.chatMenu],
      ),
      onPressed: onPressed,
      icon: AssetIcon(icon, 20),
    ),
  );
}

class AccountPanel extends StatelessWidget {
  const AccountPanel({required this.rows, super.key});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final palette = VibicPalette.of(context);
    return Material(
      color: palette[VibicColor.chatMenu],
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Divider(
                color: palette[VibicColor.chatDivider],
                height: 1,
                indent: 16,
                endIndent: 16,
              ),
            rows[i],
          ],
        ],
      ),
    );
  }
}

class AccountRow extends StatelessWidget {
  const AccountRow({
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.titleColor,
    this.height = 54,
    this.compact = false,
    super.key,
  });
  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? titleColor;
  final double height;
  final bool compact;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: compact ? 4 : 7,
        ),
        child: Row(
          children: [
            if (leading case final icon?) ...[icon, const SizedBox(width: 12)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                      letterSpacing: 0,
                      color: titleColor,
                    ),
                  ),
                  if (subtitle case final value?) ...[
                    const SizedBox(height: 2),
                    AccountHint(value),
                  ],
                ],
              ),
            ),
            if (trailing case final widget?) ...[
              const SizedBox(width: 10),
              widget,
            ],
          ],
        ),
      ),
    ),
  );
}

class AccountHint extends StatelessWidget {
  const AccountHint(this.text, {this.size = 12, super.key});
  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: size,
      height: 1.28,
      letterSpacing: 0,
      color: VibicPalette.of(context)[VibicColor.secondaryText],
    ),
  );
}

class AccountSection extends StatelessWidget {
  const AccountSection(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
    child: AccountHint(title, size: 11),
  );
}

class AccountIconTile extends StatelessWidget {
  const AccountIconTile(
    this.icon, {
    this.size = 18,
    this.width = 32,
    super.key,
  });
  final String icon;
  final double size;
  final double width;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: width,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: VibicPalette.of(context)[VibicColor.selectedFilter],
      borderRadius: BorderRadius.circular(9),
    ),
    child: AssetIcon(icon, size),
  );
}

Future<bool> confirmAccountAction(
  BuildContext context, {
  required String title,
  required String action,
  String? description,
  bool destructive = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: description != null,
        title: Text(title),
        content: description == null ? null : Text(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            style: destructive
                ? TextButton.styleFrom(foregroundColor: accountDanger)
                : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
