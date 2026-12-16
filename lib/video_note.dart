import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'vibic_api.dart';

/// The raw capture is never a candidate for upload, even if encoding fails.
class VideoNote {
  VideoNote._(this._directory);

  static const _channel = MethodChannel('vibic/video_note');
  static const _failure = VibicProblem(
    'Не удалось подготовить видеосообщение.',
  );
  final Directory _directory;
  late final video = File('${_directory.path}/video.mp4');
  late final thumbnail = File('${_directory.path}/preview.jpg');

  static Future<VideoNote> create() async {
    try {
      return VideoNote._(await Directory.systemTemp.createTemp('vibic-note-'));
    } on FileSystemException {
      throw _failure;
    }
  }

  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel', {'video': video.path});
    } on Exception {
      // A detached engine cannot receive a cancellation. The caller still
      // invalidates the upload and removes the temporary files.
    }
  }

  Future<MediaMetadata> prepare(File source) async {
    try {
      final info = await _channel
          .invokeMapMethod<String, Object?>('prepare', {
            'source': source.path,
            'video': video.path,
            'thumbnail': thumbnail.path,
          })
          .timeout(const Duration(minutes: 3));
      if (info case {'width': int w, 'height': int h, 'durationMs': int ms}) {
        final metadata = MediaMetadata(
          MediaKind.videoNote,
          width: w,
          height: h,
          durationMs: ms,
        );
        // Check both files before reserving anything in storage.
        metadata.request(await video.length());
        const MediaMetadata(MediaKind.thumbnail)
            .request(await thumbnail.length());
        return metadata;
      }
      throw _failure;
    } on VibicProblem {
      rethrow;
    } on TimeoutException {
      await cancel();
      throw _failure;
    } on Exception {
      throw _failure;
    }
  }

  Future<void> dispose() async {
    try {
      await _directory.delete(recursive: true);
    } on FileSystemException {
      // The OS may already have reclaimed the temporary directory.
    }
  }
}
