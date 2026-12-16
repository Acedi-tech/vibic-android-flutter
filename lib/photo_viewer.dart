import 'dart:math' as math;
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'chat_photo.dart';

class PhotoViewer extends StatefulWidget {
  const PhotoViewer({
    this.asset,
    this.heroTag,
    this.localPath,
    this.mediaId,
    this.photos,
    required this.author,
    this.time,
    this.canForward = false,
    super.key,
  }) : assert(
         localPath != null ||
             asset != null ||
             (mediaId != null && photos != null),
       );

  final Object? heroTag;
  final String? asset, localPath;
  final String? mediaId;
  final PhotoLoader? photos;
  final String author;
  final String? time;
  final bool canForward;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer>
    with SingleTickerProviderStateMixin {
  final _transform = TransformationController();
  late final AnimationController _zoom =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 185),
      )..addListener(
        () => _transform.value = _animation.transform(
          Curves.easeOut.transform(_zoom.value),
        ),
      );
  late Matrix4Tween _animation;
  Offset _tap = Offset.zero;
  double _drag = 0;
  bool _canDismiss = false;
  bool _controls = true;
  bool get _atRest => _transform.value.getMaxScaleOnAxis() <= 1.001;

  void _doubleTap() {
    final target = Matrix4.identity();
    if (_atRest) {
      target.translateByDouble(-2 * _tap.dx, -2 * _tap.dy, 0, 1);
      target.scaleByDouble(3, 3, 1, 1);
    }
    _animation = Matrix4Tween(begin: _transform.value.clone(), end: target);
    if (MediaQuery.disableAnimationsOf(context)) {
      _transform.value = target;
    } else {
      _zoom.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _zoom.dispose();
    _transform.dispose();
    super.dispose();
  }

  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    var feedback = 'Фото сохранено в галерею';
    try {
      final ByteData data;
      if (widget.localPath case final path?) {
        data = ByteData.sublistView(await File(path).readAsBytes());
      } else if (widget.mediaId case final id?) {
        final bytes = await widget.photos!.load(id, manual: true);
        if (!mounted) return;
        data = ByteData.sublistView(bytes);
      } else {
        data = await rootBundle.load(widget.asset!);
      }
      await Gal.putImageBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        name: 'Vibic_${DateTime.now().millisecondsSinceEpoch}',
      );
    } catch (_) {
      feedback = 'Не удалось сохранить фото';
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(feedback)));
  }

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final system = MediaQuery.viewPaddingOf(context);
    final top = math.max(40.0, system.top + 4);
    final bottom = math.max(51.0, system.bottom + 16);
    final fraction = (_drag / MediaQuery.sizeOf(context).height).clamp(
      0.0,
      1.0,
    );
    final image = widget.localPath != null
        ? Image.file(
            File(widget.localPath!),
            fit: BoxFit.contain,
            semanticLabel: 'Фотография',
          )
        : widget.mediaId == null
        ? Image.asset(
            widget.asset!,
            fit: BoxFit.contain,
            semanticLabel: 'Фотография',
          )
        : ChatPhoto(
            id: widget.mediaId!,
            loader: widget.photos!,
            manual: true,
            fit: BoxFit.contain,
            semanticLabel: 'Фотография',
            fallback: const Center(child: Icon(Icons.image_outlined)),
          );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: colors[VibicColor.photoViewerBackground].withValues(
          alpha: 1 - 0.85 * fraction,
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _controls = !_controls),
              onDoubleTapDown: (d) => _tap = d.localPosition,
              onDoubleTap: _doubleTap,
              child: AnimatedSlide(
                offset: Offset(0, fraction),
                duration: _drag == 0
                    ? const Duration(milliseconds: 145)
                    : Duration.zero,
                child: InteractiveViewer(
                  transformationController: _transform,
                  maxScale: 5,
                  onInteractionStart: (d) {
                    _zoom.stop();
                    _canDismiss = _atRest && d.pointerCount == 1;
                  },
                  onInteractionUpdate: (d) {
                    if (d.pointerCount != 1 || !_atRest) {
                      _canDismiss = false;
                      if (_drag != 0) setState(() => _drag = 0);
                    }
                    if (!_canDismiss) return;
                    setState(
                      () => _drag = math.max(0, _drag + d.focalPointDelta.dy),
                    );
                  },
                  onInteractionEnd: (d) {
                    if (_canDismiss &&
                        _atRest &&
                        (_drag > MediaQuery.sizeOf(context).height * .13 ||
                            (_drag > 16 &&
                                d.velocity.pixelsPerSecond.dy > 760))) {
                      Navigator.of(context).pop();
                    } else if (_drag > 0) {
                      setState(() => _drag = 0);
                    }
                  },
                  child: widget.heroTag == null
                      ? image
                      : Hero(tag: widget.heroTag!, child: image),
                ),
              ),
            ),
            if (_controls && _drag == 0) ...[
              Positioned(
                left: system.left + 12,
                top: top,
                child: _ViewerButton(
                  label: 'Назад',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const AssetIcon('photo-viewer-back', 40),
                  includesBackground: true,
                ),
              ),
              Positioned(
                right: system.right + 12,
                top: top,
                child: _ViewerButton(
                  label: 'Скачать фото',
                  onPressed: _saving ? null : _save,
                  icon: const AssetIcon('photo-viewer-download', 24),
                ),
              ),
              Positioned(
                left: system.left + 60,
                right: system.right + 60,
                bottom: bottom,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.author,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors[VibicColor.text],
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (widget.time case final time?) ...[
                      const SizedBox(height: 4),
                      Text(
                        time,
                        style: TextStyle(
                          color: colors[VibicColor.photoViewerSubtitle],
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.canForward)
                Positioned(
                  right: system.right + 12,
                  bottom: bottom,
                  child: _ViewerButton(
                    label: 'Переслать фото',
                    onPressed: () => Navigator.of(context).pop(true),
                    icon: const AssetIcon('photo-viewer-forward', 24),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ViewerButton extends StatelessWidget {
  const _ViewerButton({
    required this.label,
    required this.onPressed,
    required this.icon,
    this.includesBackground = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final Widget icon;
  final bool includesBackground;

  @override
  Widget build(BuildContext context) => Material(
    color: includesBackground
        ? Colors.transparent
        : VibicPalette.of(context)[VibicColor.photoViewerButton],
    shape: const CircleBorder(),
    child: SizedBox.square(
      dimension: 40,
      child: IconButton(
        padding: EdgeInsets.zero,
        tooltip: label,
        onPressed: onPressed,
        icon: icon,
      ),
    ),
  );
}
