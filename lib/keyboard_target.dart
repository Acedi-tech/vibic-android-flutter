import 'package:material_ui/material_ui.dart';

/// Android's destination keyboard inset in physical pixels.
class KeyboardTarget extends InheritedWidget {
  const KeyboardTarget({required this.pixels, required super.child, super.key});

  final int? pixels;

  static double? maybeOf(BuildContext context) {
    final pixels = context
        .dependOnInheritedWidgetOfExactType<KeyboardTarget>()
        ?.pixels;
    return pixels == null ? null : pixels / View.of(context).devicePixelRatio;
  }

  @override
  bool updateShouldNotify(KeyboardTarget oldWidget) =>
      pixels != oldWidget.pixels;
}
