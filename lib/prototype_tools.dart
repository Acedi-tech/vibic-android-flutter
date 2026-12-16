import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'demo_space.dart';
import 'theme.dart';

const prototypePlatform = MethodChannel('vibic/ios-preview');

void notice(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(text),
        duration: const Duration(seconds: 2),
      ),
    );
}

Future<Uint8List> _render(GlobalKey key, double ratio) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: ratio);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

Future<ImageSource?> pickSource(BuildContext context) =>
    showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Из галереи'),
              onTap: () => Navigator.pop(c, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Камера'),
              onTap: () => Navigator.pop(c, ImageSource.camera),
            ),
          ],
        ),
      ),
    );

Future<Uint8List?> cropPhoto(BuildContext context, Uint8List bytes) async {
  final key = GlobalKey();
  final photo = MemoryImage(bytes);
  await precacheImage(photo, context);
  if (!context.mounted) return null;
  return showDialog<Uint8List>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Кадрирование фото'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: ClipOval(
              child: RepaintBoundary(
                key: key,
                child: InteractiveViewer(
                  maxScale: 5,
                  child: Image(image: photo, fit: BoxFit.cover),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Увеличьте и переместите фото',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () async {
            final cropped = await _render(key, 3);
            if (c.mounted) Navigator.pop(c, cropped);
          },
          child: const Text('Готово'),
        ),
      ],
    ),
  );
}

Future<Uint8List?> chooseAvatar(BuildContext context) async {
  final source = await pickSource(context);
  if (source == null) return null;
  try {
    final image = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1500,
      maxHeight: 1500,
    );
    if (image == null) return null;
    final bytes = await image.readAsBytes();
    if (context.mounted) return await cropPhoto(context, bytes);
  } catch (_) {
    if (context.mounted)
      notice(
        context,
        'Не удалось открыть фото. Проверьте доступ к камере и медиатеке.',
      );
  }
  return null;
}

Future<void> showVibicCode(
  BuildContext context, {
  required String name,
  required String url,
  DemoSpace? space,
}) async {
  final key = GlobalKey();
  var status = '';
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, update) {
        Future<void> run(String action) async {
          try {
            if (action == 'scan') {
              final source = await pickSource(c);
              if (source == null) return;
              final image = await ImagePicker().pickImage(
                source: source,
                maxWidth: 1800,
                maxHeight: 1800,
              );
              if (image == null) return;
              final value = await prototypePlatform.invokeMethod<String>(
                'scan',
                image.path,
              );
              if (!c.mounted) return;
              final uri = Uri.tryParse(value ?? '');
              if (uri == null ||
                  uri.host != 'vibic.app' ||
                  uri.scheme != 'https' ||
                  uri.pathSegments.isEmpty) {
                update(() => status = 'QR-код Vibic не найден');
                return;
              }
              Navigator.pop(c);
              space!.openLink!(value!);
              return;
            }
            if (action == 'image') {
              await prototypePlatform.invokeMethod<void>(
                'copyPNG',
                await _render(key, 3),
              );
            } else {
              await Clipboard.setData(ClipboardData(text: url));
            }
            if (c.mounted)
              update(
                () => status = action == 'image'
                    ? 'QR-код скопирован'
                    : 'Ссылка скопирована',
              );
          } catch (_) {
            if (c.mounted)
              update(() => status = 'Не удалось выполнить действие');
          }
        }

        return Dialog(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 18,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      onPressed: () => Navigator.pop(c),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                RepaintBoundary(
                  key: key,
                  child: ColoredBox(
                    color: Colors.white,
                    child: QrImageView(
                      data: url,
                      size: 190,
                      padding: const EdgeInsets.all(14),
                      semanticsLabel: 'QR-код профиля',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    status.isEmpty ? 'QR-код' : status,
                    style: TextStyle(
                      color: VibicPalette.of(c)[VibicColor.accent],
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => run('link'),
                  icon: const Icon(Icons.link),
                  label: const Text('Скопировать ссылку'),
                ),
                if (Theme.of(c).platform == TargetPlatform.iOS) ...[
                  TextButton.icon(
                    onPressed: () => run('image'),
                    icon: const Icon(Icons.copy),
                    label: const Text('Скопировать QR-код'),
                  ),
                  if (space?.openLink != null)
                    FilledButton.icon(
                      onPressed: () => run('scan'),
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('Сканировать'),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}
