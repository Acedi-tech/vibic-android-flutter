import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'demo_chats.dart';

class VoiceAutoplay {
  static const _storage = FlutterSecureStorage();
  static const _key = 'vibic.voice.autoplay';

  static Future<bool> read() async {
    try {
      return await _storage.read(key: _key) != 'false';
    } catch (_) {
      // Don't start another recording if the saved preference is inaccessible.
      return false;
    }
  }

  static Future<void> save(bool enabled) =>
      _storage.write(key: _key, value: enabled.toString());

  // History is stored oldest first, regardless of the list's scroll direction.
  static PreviewMessage? next(
    List<PreviewMessage> history,
    PreviewMessage current,
  ) {
    if (current.type != MessageType.voice) return null;
    final index = history.indexWhere(
      (m) =>
          identical(m, current) ||
          (current.serverId != null &&
              m.serverId == current.serverId &&
              m.mediaId == current.mediaId &&
              m.type == MessageType.voice),
    );
    if (index < 0 || index + 1 >= history.length) return null;
    final next = history[index + 1];
    if (next.type != MessageType.voice || identical(current, next)) return null;
    // Never jump across a gap in a partially loaded server history.
    if (current.serverSeq case final seq?) {
      if (next.serverSeq != seq + 1) return null;
    }
    if (next.serverId != null && next.mediaId == null && next.mediaPath == null)
      return null;
    return next;
  }
}
