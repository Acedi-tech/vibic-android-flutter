import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import 'chat_api.dart';
import 'demo_chats.dart';
import 'prototype_tools.dart';
import 'vibic_api.dart';

/// One selection, one destination and one message key even after a timeout.
/// Keep the completed upload for a retry, never a signed URL or bearer token.
class ChatAttachment {
  ChatAttachment(this.chat, this.chatId, this.source, {String? requestId})
    : requestId = requestId ?? const Uuid().v4(),
      _session = chat.api.activeSession;

  final ChatApi chat;
  final String chatId, requestId;
  final PreviewMessage source;
  final ({Uri server, String account, int generation})? _session;
  String? _mediaId;
  Uint8List? _poster;

  Future<PreviewMessage> send({
    required bool Function() allowed,
    void Function(String, Uint8List)? onPoster,
  }) async {
    void check() {
      if (_session == null ||
          _session != chat.api.activeSession ||
          !allowed()) {
        throw const VibicProblem('Отправка в этот чат недоступна.');
      }
    }

    check();
    final type = switch (source.type) {
      MessageType.photo || MessageType.video => 'album',
      MessageType.voice => 'voice',
      MessageType.videoNote => 'video_note',
      MessageType.text => throw ArgumentError('Text is not an attachment'),
    };
    if (_mediaId == null) {
      final prepared = await _prepare();
      try {
        check();
        _mediaId = await chat.api.uploadFile(prepared.file, prepared.metadata);
      } finally {
        if (prepared.temporary) {
          try {
            await prepared.file.delete();
          } on FileSystemException {
            /* OS cache */
          }
        }
      }
    }
    check();
    if (_poster case final image?) onPoster?.call(_mediaId!, image);
    final result = await chat.send(chatId, requestId, {
      'type': type,
      'attachments': [
        {'media_id': _mediaId},
      ],
    });
    check();
    if (!result.outgoing ||
        result.mediaId != _mediaId ||
        result.type != source.type) {
      throw const VibicProblem(
        'Сервер не подтвердил вложение. Обновите переписку.',
      );
    }
    return result;
  }

  Future<({File file, MediaMetadata metadata, bool temporary})>
  _prepare() async {
    const invalid = VibicProblem('Не удалось подготовить вложение.');
    final path = source.mediaPath;
    if (path == null || path.isEmpty) throw invalid;
    final file = File(path);
    if (!await file.exists())
      throw const VibicProblem('Выберите файл ещё раз.');
    if (source.type == MessageType.voice) {
      return (
        file: file,
        temporary: false,
        metadata: MediaMetadata(
          MediaKind.voice,
          fileName: 'voice.m4a',
          durationMs: source.duration?.inMilliseconds,
          waveform: source.waveform.isEmpty
              ? null
              : [
                  for (final s in source.waveform)
                    (s.clamp(0, 1) * 255).round(),
                ],
        ),
      );
    }
    if (source.type == MessageType.photo) {
      if (await file.length() > MediaKind.image.mebibytes * 1024 * 1024) {
        throw const VibicProblem('Выберите фото до 10 МБ.');
      }
      final buffer = await ui.ImmutableBuffer.fromFilePath(path);
      try {
        final image = await ui.ImageDescriptor.encoded(buffer);
        try {
          return (
            file: file,
            temporary: false,
            metadata: MediaMetadata(
              MediaKind.image,
              fileName: switch (path.toLowerCase().split('.').last) {
                'jpg' || 'jpeg' => 'photo.jpg',
                'png' => 'photo.png',
                'heic' => 'photo.heic',
                'webp' => 'photo.webp',
                _ => null,
              },
              width: image.width,
              height: image.height,
            ),
          );
        } finally {
          image.dispose();
        }
      } finally {
        buffer.dispose();
      }
    }
    final circle = source.type == MessageType.videoNote;
    if (!Platform.isIOS) {
      if (circle) throw const VibicProblem('Нужна квадратная видеозапись.');
      return (
        file: file,
        temporary: false,
        metadata: MediaMetadata(
          MediaKind.video,
          durationMs: source.duration?.inMilliseconds,
        ),
      );
    }
    try {
      final data = await prototypePlatform.invokeMapMethod<String, dynamic>(
        'prepareChatVideo',
        {'path': path, 'circle': circle},
      );
      if (data == null || data['path'] is! String || data['path'] == path)
        throw invalid;
      _poster = data['poster'] as Uint8List?;
      return (
        file: File(data['path']),
        temporary: true,
        metadata: MediaMetadata(
          circle ? MediaKind.videoNote : MediaKind.video,
          fileName: circle ? 'circle.mp4' : 'video.mp4',
          width: data['width'] as int,
          height: data['height'] as int,
          durationMs: data['duration'] as int,
        ),
      );
    } on PlatformException {
      throw const VibicProblem(
        'Не удалось обработать видео. Проверьте файл и свободное место.',
      );
    }
  }
}
