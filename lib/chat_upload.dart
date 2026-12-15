import 'dart:io';

import 'package:uuid/uuid.dart';

import 'chat_api.dart';
import 'demo_chats.dart';
import 'vibic_api.dart';

/// Bound to the account and conversation at the start of capture.
class ChatUpload {
  ChatUpload(this._chat, this._chatId)
    : _generation = _chat.api.sessionGeneration;

  final ChatApi _chat;
  final String _chatId;
  final int _generation;
  final _cancellation = UploadCancellation();

  void cancel() => _cancellation.cancel();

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
      return await _publish(metadata.kind.wire, id);
    } finally {
      try {
        await file.delete();
      } on FileSystemException {
        // OS-managed temporary storage may already have been cleared.
      }
    }
  }

  Future<PreviewMessage> _publish(String type, String mediaId) async {
    final id = const Uuid().v4();
    final body = {
      'type': type,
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
            message.type != MessageType.voice) {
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
