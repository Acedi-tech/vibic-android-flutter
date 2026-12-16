import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The page stays put while the lens previews the destination of a drag.
class IosGlassSelector extends StatefulWidget {
  const IosGlassSelector({
    required this.index,
    required this.actions,
    required this.content,
    super.key,
  });

  final int index;
  final List<VoidCallback?> actions;
  final Widget Function(int highlighted, bool pressed) content;

  @override
  State<IosGlassSelector> createState() => _IosGlassSelectorState();
}

class _IosGlassSelectorState extends State<IosGlassSelector> {
  double? _position;
  double _grab = 0;
  bool _dragging = false;
  double get _slot => context.size!.width / widget.actions.length;
  int get _highlight => _position?.round() ?? widget.index;
  bool _enabled(int index) =>
      index == widget.index || widget.actions[index] != null;

  void _down(DragDownDetails details) {
    final finger = details.localPosition.dx / _slot - .5;
    final index = finger.round().clamp(0, widget.actions.length - 1);
    if (!_enabled(index)) return;
    _grab = finger - index;
    setState(() => _position = index.toDouble());
  }

  void _move(Offset finger) {
    final size = context.size!;
    final last = widget.actions.length - 1;
    var next = (finger.dx / _slot - .5 - _grab).clamp(0.0, last.toDouble());
    if (!(Offset.zero & size).inflate(32).contains(finger)) {
      // A fast outward sweep can cross the end tab between pointer samples.
      // Keep that destination, but cancel a vertical escape from the middle.
      final end = next.round();
      final outward =
          (end == last && (_highlight == last || finger.dx >= size.width)) ||
          (end == 0 && (_highlight == 0 || finger.dx <= 0));
      if (!_dragging || !outward || finger.dy > size.height || !_enabled(end)) {
        _reset();
        return;
      }
      next = end.toDouble();
    }
    if (!_enabled(next.round())) return;
    if (_highlight != next.round()) HapticFeedback.selectionClick();
    setState(() {
      _dragging = true;
      _position = next;
    });
  }

  void _reset() {
    if (_position == null) return;
    setState(() {
      _position = null;
      _dragging = false;
    });
  }

  void _release() {
    final action = _dragging ? widget.actions[_highlight] : null;
    _reset();
    action?.call();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final pressed = _position != null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onHorizontalDragDown: _down,
      onHorizontalDragStart: (d) => _move(d.localPosition),
      onHorizontalDragUpdate: (d) => _move(d.localPosition),
      onHorizontalDragCancel: _reset,
      onHorizontalDragEnd: (_) => _release(),
      // Flutter also ends an accepted horizontal drag on a pointer cancel.
      // Drop the preview before the recognizer can commit that gesture.
      child: Listener(
        onPointerCancel: (_) => _reset(),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final width = bounds.maxWidth / widget.actions.length;
            return Stack(
              children: [
                AnimatedPositioned(
                  duration: _dragging || reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  left: width * (_position ?? widget.index.toDouble()),
                  width: width,
                  top: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: AnimatedContainer(
                      key: const ValueKey('ios-glass-lens'),
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      margin: EdgeInsets.all(pressed ? 1.5 : 4),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(40),
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: pressed ? .58 : (dark ? .15 : .78),
                          ),
                          width: .8,
                        ),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          stops: const [0, .32, .74, 1],
                          colors: dark
                              ? [
                                  Color(pressed ? 0x82f7f0ff : 0x48f7f0ff),
                                  Color(pressed ? 0x428d82ab : 0x328d82ab),
                                  Color(pressed ? 0x50665d8a : 0x32665d8a),
                                  Color(pressed ? 0x76e8d9ff : 0x44e8d9ff),
                                ]
                              : [
                                  Colors.white,
                                  Color(pressed ? 0xdbede1ff : 0xaff2eaff),
                                  Color(pressed ? 0xc2d6b8ff : 0x99e1cffb),
                                  Colors.white,
                                ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: dark
                                ? const Color(0x22000000)
                                : const Color(0x2574539b),
                            blurRadius: pressed ? 9 : 4,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                widget.content(_highlight, pressed && !reduceMotion),
              ],
            );
          },
        ),
      ),
    );
  }
}
