import 'dart:async';

import 'package:sqflite/sqflite.dart';

import 'chat_api.dart';
import 'chat_realtime.dart';
import 'message_outbox.dart';
import 'outbox_store.dart';
import 'vibic_api.dart';

/// Transport for a single authenticated account. The caller explicitly opens
/// it when the conversation can show waiting items and expose cancellation.
class OutboxSession {
  OutboxSession._(this._chat, this.queue, this._onFailure);
  final ChatApi _chat;
  final MessageOutbox queue;
  final void Function(VibicProblem) _onFailure;
  StreamSubscription<RealtimeNotice>? _events;
  Future<void>? _closing;

  static Future<OutboxSession> open(
    ChatApi chat, {
    required void Function() onDelivered,
    required void Function(VibicProblem) onFailure,
    DatabaseFactory? factory,
    String? directory,
    DateTime Function()? clock,
  }) async {
    const expired = VibicProblem('Сессия завершилась.', status: 401);
    final scope = chat.api.activeSession;
    if (scope == null) throw expired;
    final store = await OutboxStore.open(
      server: scope.server,
      account: scope.account,
      factory: factory,
      directory: directory,
    );
    if (chat.api.activeSession != scope) {
      await store.close(erase: true);
      throw expired;
    }
    final queue = MessageOutbox(
      store: store,
      clock: clock,
      send: (item) {
        if (chat.api.activeSession != scope) throw expired;
        return chat.send(item.chatId, item.id, item.body);
      },
      canSend: (id) async {
        if (chat.api.activeSession != scope) throw expired;
        return (await chat.getChat(id)).canSend;
      },
      onDelivered: onDelivered,
      onFailure: onFailure,
    );
    final session = OutboxSession._(chat, queue, onFailure);
    chat.api.sessionExpired.addListener(session._expire);
    session._events = chat.realtime?.events.listen(session._onEvent);
    return session;
  }

  void _onEvent(RealtimeNotice notice) {
    if (_closing != null) return;
    if (notice is RealtimeSync) {
      if (!notice.disconnected) queue.resume();
      return;
    }
    if (notice is! RealtimeFrame) return;
    final id = notice.chatId;
    if (id == null) return;
    final role = notice.payload['my_role'];
    if (notice.type == 'chat.removed') {
      _permission(id, false);
    } else if (notice.type == 'chat.updated' && role is String) {
      if (role == 'subscriber') _permission(id, false);
      if (role == 'owner' || role == 'admin' || role == 'member')
        _permission(id, true);
    }
  }

  void _permission(String id, bool allowed) {
    unawaited(
      queue.permission(id, allowed).catchError((Object _) {
        if (_closing == null) _onFailure(MessageOutbox.unavailable);
      }),
    );
  }

  void _expire() {
    if (_chat.api.sessionExpired.value) {
      unawaited(
        close(erase: true)
            .catchError((Object _) => _onFailure(MessageOutbox.unavailable)),
      );
    }
  }

  Future<void> close({required bool erase}) => _closing ??= _stop(erase);

  Future<void> _stop(bool erase) async {
    _chat.api.sessionExpired.removeListener(_expire);
    final closed = queue.close(erase: erase);
    await _events?.cancel();
    await closed;
  }
}
