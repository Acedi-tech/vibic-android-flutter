import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'dart:io';

import 'demo_chats.dart';
import 'prototype_tools.dart';

String localTime() {
  final now = TimeOfDay.now();
  return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
}

Future<void> addEmoji(BuildContext context, TextEditingController draft) async {
  final emoji = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: GridView.extent(
        maxCrossAxisExtent: 56,
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        children: [
          for (final e
              in '😀 😁 😂 🥹 😍 🥳 😎 😇 🙂 🫶 🤗 🙃 😅 😭 🫠 🥰 😘 😋 🤔 😳 😴 🤩 🤝 👍 👎 🙌 👏 💪 🔥 ✨ ❤️ 💜 🐾 🌿 🌞 🌙 🎉 🚀 ☕️ 📷'
                  .split(' '))
            InkWell(
              onTap: () => Navigator.pop(c, e),
              child: Center(
                child: Text(e, style: const TextStyle(fontSize: 26)),
              ),
            ),
        ],
      ),
    ),
  );
  if (!context.mounted || emoji == null) return;
  final sel = draft.selection;
  final start = sel.isValid ? sel.start : draft.text.length;
  final end = sel.isValid ? sel.end : start;
  draft.value = TextEditingValue(
    text: draft.text.replaceRange(start, end, emoji),
    selection: TextSelection.collapsed(offset: start + emoji.length),
  );
}

Future<PreviewMessage?> pickAttachment(BuildContext context) async {
  final kind = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in const [
            ('image', 'Фото из галереи', Icons.photo_outlined),
            ('camera', 'Снять фото', Icons.photo_camera_outlined),
            ('video', 'Видео из галереи', Icons.video_library_outlined),
            ('film', 'Снять видео', Icons.videocam_outlined),
          ])
            ListTile(
              leading: Icon(item.$3),
              title: Text(item.$2),
              onTap: () => Navigator.pop(c, item.$1),
            ),
        ],
      ),
    ),
  );
  if (kind == null || !context.mounted) return null;
  final picker = ImagePicker();
  try {
    if (kind == 'video' || kind == 'film') {
      final file = await picker.pickVideo(
        source: kind == 'film' ? ImageSource.camera : ImageSource.gallery,
      );
      if (file == null) return null;
      final player = VideoPlayerController.file(File(file.path));
      try {
        await player.initialize();
        final duration = player.value.duration;
        return PreviewMessage(
          '${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}',
          localTime(),
          type: MessageType.video,
          outgoing: true,
          mediaPath: file.path,
          duration: duration,
        );
      } finally {
        await player.dispose();
      }
    }
    final image = await picker.pickImage(
      source: kind == 'camera' ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 2400,
      maxHeight: 2400,
      imageQuality: 90,
      requestFullMetadata: false,
    );
    if (image == null) return null;
    return PreviewMessage(
      'Фото',
      localTime(),
      type: MessageType.photo,
      outgoing: true,
      mediaPath: image.path,
    );
  } catch (_) {
    if (context.mounted)
      notice(
        context,
        'Не удалось открыть вложение. Проверьте доступ к медиатеке или камере.',
      );
    return null;
  }
}
