import 'dart:io';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import 'chat_api.dart';
import 'demo_chats.dart';
import 'vibic_api.dart';
import 'video_note.dart';

/// Bound to the account and conversation at the start of capture.
class ChatUpload {
  ChatUpload(this._chat, this._chatId, {this.onPoster})
    : _generation = _chat.api.sessionGeneration;

  final void Function(String, Uint8List)? onPoster;
  final ChatApi _chat;
  final String _chatId;
  final int _generation;
  final _cancellation = UploadCancellation();

  VideoNote? _encoding;

  void cancel() {
    _cancellation.cancel();
    _encoding?.cancel();
  }

  void _check() {
    _cancellation.check();
    if (_chat.api.sessionGeneration != _generation ||
        _chat.api.sessionExpired.value ||
        !validResourceId(_chatId)) {
      throw const VibicProblem('Отправка недоступна.');
    }
  }

  /// Takes ownership only of the temporary recording made by ChatRecorder.
  Future<PreviewMessage> sendRecording(PreviewMessage recording) async {
    final path = recording.mediaPath;
    const invalid = VibicProblem('Не удалось прочитать запись.');
    if (path == null || path.isEmpty) throw invalid;
    final file = File(path);
    try {
      _check();
      if (recording.type == MessageType.videoNote) {
        return await _sendVideo(file);
      }
      if (recording.type != MessageType.voice ||
          recording.waveform.any((v) => !v.isFinite))
        throw invalid;
      final metadata = MediaMetadata(
        MediaKind.voice,
        durationMs: recording.duration?.inMilliseconds,
        waveform: recording.waveform.isEmpty
            ? null
            : recording.waveform
                  .map((v) => (v.clamp(0, 1) * 255).round())
                  .toList(),
      );
      final id = await _chat.api.uploadFile(
        file,
        metadata,
        cancellation: _cancellation,
      );
      return await _publish(metadata.kind, id);
    } finally {
      try {
        await file.delete();
      } on FileSystemException {
        // OS-managed temporary storage may already have been cleared.
      }
    }
  }

  Future<PreviewMessage> _sendVideo(File source) async {
    final note = await VideoNote.create();
    _chat.api.sessionExpired.addListener(cancel);
    try {
      _check();
      _encoding = note;
      final MediaMetadata info;
      try {
        info = await note.prepare(source);
      } finally {
        _encoding = null;
        _check();
      }
      final preview = await _chat.api.uploadFile(
        note.thumbnail,
        MediaMetadata(
          MediaKind.thumbnail,
          width: info.width,
          height: info.height,
        ),
        cancellation: _cancellation,
      );
      _check();
      final media = await _chat.api.uploadFile(
        note.video,
        MediaMetadata(
          MediaKind.videoNote,
          width: info.width,
          height: info.height,
          durationMs: info.durationMs,
          thumbnailId: preview,
        ),
        cancellation: _cancellation,
      );
      _check();
      if (onPoster != null) {
        try {
          final bytes = await note.thumbnail.readAsBytes();
          _check();
          onPoster!(media, bytes);
        } on FileSystemException {
          // The server already has the thumbnail, a local copy is optional.
        }
      }
      return await _publish(MediaKind.videoNote, media);
    } finally {
      _chat.api.sessionExpired.removeListener(cancel);
      await note.dispose();
    }
  }

  Future<PreviewMessage> _publish(MediaKind kind, String mediaId) async {
    final expected = kind == MediaKind.videoNote
        ? MessageType.videoNote
        : MessageType.voice;
    final id = const Uuid().v4();
    final body = {
      'type': kind.wire,
      'attachments': [
        {'media_id': mediaId},
      ],
    };
    // Only the final POST is idempotent (D5). Never restart presign on timeout.
    for (var attempt = 0; ; attempt++) {
      _check();
      try {
        final message = await _chat.send(
          _chatId,
          id,
          body,
          cancellation: _cancellation,
        );
        _check();
        if (message.mediaId != mediaId ||
            !message.outgoing ||
            message.type != expected) {
          throw const VibicProblem('Не удалось подтвердить отправку записи.');
        }
        return message;
      } on VibicProblem catch (error) {
        if (attempt != 0 ||
            error.retryAfter != null ||
            !(error.connectionFailed ||
                {502, 503, 504}.contains(error.status))) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }
}
