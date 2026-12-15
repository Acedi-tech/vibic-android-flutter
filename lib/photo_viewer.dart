import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'chat_photo.dart';

class PhotoViewer extends StatefulWidget {
  const PhotoViewer({
    this.asset,
    this.mediaId,
    this.photos,
    required this.author,
    this.time,
    this.canForward = false,
    super.key,
  }) : assert(asset != null || (mediaId != null && photos != null));

  final String? asset;
  final String? mediaId;
  final PhotoLoader? photos;
  final String author;
  final String? time;
  final bool canForward;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    var feedback = 'Фото сохранено в галерею';
    try {
      final ByteData data;
      if (widget.mediaId case final id?) {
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
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: colors[VibicColor.photoViewerBackground],
        body: Stack(
          fit: StackFit.expand,
          children: [
            InteractiveViewer(
              maxScale: 4,
              child: widget.mediaId == null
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
                    ),
            ),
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
