part of 'chat_api.dart';

/// Recheck the current copy and current role. A cached bubble alone is never
/// sufficient to authorize a write. The server has the last word on races.
extension MessageActions on ChatApi {
  static const _unavailable = VibicProblem('Сообщение больше недоступно.');
  static const _denied = VibicProblem('Действие с сообщением недоступно.');

  Future<VibicJson> _currentMessage(
    String chatId,
    PreviewMessage original,
  ) async {
    final id = original.serverId, seq = original.serverSeq;
    if (!validResourceId(chatId) ||
        id == null ||
        !validResourceId(id) ||
        seq == null ||
        seq <= 0)
      throw _unavailable;
    final data = await api.authorized(
      'GET',
      '/chats/${Uri.encodeComponent(chatId)}/messages',
      query: {'around_seq': '$seq', 'limit': '2'},
      expectedStatuses: const {200},
    );
    final items = data['items'];
    if (items is! List || items.length > 2) throw _unavailable;
    final match = items
        .whereType<VibicJson>()
        .where((m) => m['seq'] == seq || m['id'] == id)
        .toList();
    if (match.length != 1) throw _unavailable;
    final row = match.single;
    if (row['id'] != id ||
        row['chat_id'] != chatId ||
        row['seq'] != seq ||
        row['is_mine'] is! bool ||
        row['event_seq'] is! int ||
        (row['event_seq'] as int) <= 0 ||
        row['deleted'] == true ||
        (original.serverEventSeq != null &&
            row['event_seq'] != original.serverEventSeq)) {
      throw _unavailable;
    }
    return row;
  }

  Future<VibicJson> _authorizeAction(
    String chatId,
    PreviewMessage original, {
    required bool deleting,
  }) async {
    final revision = _accessRevision[chatId];
    final session = api.sessionGeneration;
    final row = await _currentMessage(chatId, original);
    if (revision != _accessRevision[chatId] || session != api.sessionGeneration)
      throw _unavailable;
    final data = await api.authorized(
      'GET',
      '/chats/${Uri.encodeComponent(chatId)}',
      expectedStatuses: const {200},
    );
    final chat = _details(chatId, data);
    if (revision != _accessRevision[chatId] ||
        session != api.sessionGeneration ||
        chat.isGuest ||
        chat.clearedSeq >= original.serverSeq! ||
        chat.restriction != null)
      throw _unavailable;
    final elevated =
        chat.type == ChatType.community &&
        const {'owner', 'admin'}.contains(data['my_role']);
    final mine = row['is_mine'] == true;
    if (deleting) {
      if (!mine && !elevated) throw _denied;
    } else {
      if (!(chat.isChannel ? elevated : mine) ||
          !const {'text', 'album', 'file'}.contains(row['type']) ||
          !row.containsKey('forwarded_from') ||
          row['forwarded_from'] != null)
        throw _denied;
    }
    return row;
  }

  Future<PreviewMessage> editContent(
    String chatId,
    PreviewMessage original,
    String? content,
  ) async {
    if (content != null &&
        (content.trim().isEmpty || content.runes.length > 4096)) {
      throw const VibicProblem('Введите текст от 1 до 4096 символов.');
    }
    final row = await _authorizeAction(chatId, original, deleting: false);
    if (content == null && row['type'] == 'text') throw _denied;
    final id = original.serverId!;
    final updated = await api.authorized(
      'PATCH',
      '/messages/${Uri.encodeComponent(id)}',
      body: {'content': content},
      expectedStatuses: const {200},
    );
    if (updated['chat_id'] != chatId ||
        updated['id'] != id ||
        updated['seq'] != original.serverSeq ||
        updated['type'] != row['type'] ||
        !updated.containsKey('content') ||
        updated['content'] != content ||
        updated['forwarded_from'] != null ||
        updated['event_seq'] is! int ||
        updated['event_seq'] <= row['event_seq'])
      throw _unavailable;
    final message = _decodeChatData(
      () => _message(
        updated,
        readByOthers: original.read ? original.serverSeq! : 0,
      ),
    );
    await local?.advance(chatId, event: message.serverEventSeq);
    return message;
  }

  /// Only for the explicit delete-for-everyone confirmation.
  Future<void> deleteForEveryone(String chatId, PreviewMessage original) async {
    await _authorizeAction(chatId, original, deleting: true);
    await api.authorized(
      'DELETE',
      '/messages/${Uri.encodeComponent(original.serverId!)}',
      expectedStatuses: const {204},
    );
    _mediaRevision++;
    photos.invalidate();
    // DELETE returns no event cursor. Invalidate the saved window until a
    // fresh server response can establish a new one.
    await local?.invalidateWindow(chatId);
  }
}
