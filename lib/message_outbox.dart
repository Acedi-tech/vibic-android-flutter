import 'dart:async';
import 'dart:math' as math;

import 'demo_chats.dart';
import 'outbox_store.dart';
import 'vibic_api.dart';

/// D5 applies to text messages here. Other mutations never enter this queue.
class MessageOutbox {
  MessageOutbox({
    required this.store,
    required this.send,
    required this.canSend,
    required this.onDelivered,
    required this.onFailure,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final OutboxStore store;
  final Future<PreviewMessage> Function(PendingText) send;
  final Future<bool> Function(String) canSend;
  final void Function() onDelivered;
  final void Function(VibicProblem) onFailure;
  final DateTime Function() _clock;
  final _blocked = <String>{};
  final _canceled = <String>{};
  Future<void> _tail = Future.value();
  bool _closed = false;
  bool _paused = false;
  bool _scheduled = false;
  Timer? _timer;
  static const unavailable = VibicProblem(
    'Не удалось открыть очередь сообщений.',
  );
  static const denied = VibicProblem(
    'Отправка в этот чат недоступна.',
    status: 403,
  );
  int get _now => _clock().millisecondsSinceEpoch;

  // One actor per account. A failed operation cannot poison the next one.
  Future<T> _run<T>(Future<T> Function() action) {
    final result = _tail.then((_) async {
      if (_closed) throw unavailable;
      try {
        return await action();
      } on VibicProblem {
        rethrow;
      } catch (_) {
        throw unavailable;
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  bool _allowed(PendingText item) =>
      !_closed &&
      !_blocked.contains(item.chatId) &&
      !_canceled.contains(item.id);

  /// Null means durably queued. A successful response is returned only after
  /// the server has acknowledged this specific id.
  Future<PreviewMessage?> submit(PendingText item) => _run(() async {
    if (!_allowed(item)) throw denied;
    final entries = await store.pending();
    final previous = entries.where((e) => e.id == item.id).firstOrNull;
    if (previous != null) {
      if (previous.chatId != item.chatId || previous.text != item.text) {
        throw const VibicProblem(
          'Содержимое сообщения изменилось.',
          status: 409,
        );
      }
      _wake();
      return null;
    }
    await store.add(item);
    if (!_allowed(item)) {
      await store.remove(item.id);
      throw denied;
    }
    if (_paused || entries.any((e) => e.chatId == item.chatId)) {
      _wake();
      return null;
    }
    try {
      return await _attempt(item, verify: false);
    } finally {
      if (!_closed) await _arm();
    }
  });

  Future<PreviewMessage?> _attempt(
    PendingText item, {
    required bool verify,
  }) async {
    try {
      if (!_allowed(item)) return null;
      if (verify && !await canSend(item.chatId)) throw denied;
      // Local cancellation is not a 403. Leave other messages in this chat intact.
      if (!_allowed(item)) return null;
      if (_paused) return null;
      final response = await send(item);
      await store.remove(item.id);
      return response;
    } on VibicProblem catch (e) {
      final status = e.status;
      if (_closed) return null;
      if (_allowed(item) &&
          (e.connectionFailed ||
              status == 408 ||
              status == 429 ||
              (status != null && status >= 500 && status < 600))) {
        final backoff = math.min(60, 2 << math.min(5, item.attempts));
        final seconds = math.max(backoff, e.retryAfter ?? 0);
        await store.defer(item.delayUntil(_now + seconds * 1000));
        return null;
      }
      await store.remove(item.id);
      if (_canceled.contains(item.id)) return null;
      rethrow;
    }
  }

  Future<void> _arm() async {
    _timer?.cancel();
    if (_closed || _paused) return;
    final chats = <String>{};
    int? first;
    for (final item in await store.pending()) {
      if (!chats.add(item.chatId) || !_allowed(item)) continue;
      first = first == null ? item.retryAt : math.min(first, item.retryAt);
    }
    if (first != null && !_closed && !_paused) {
      _timer = Timer(Duration(milliseconds: math.max(0, first - _now)), _wake);
    }
  }

  Future<void> drain() => _run(() async {
    final waiting = <String>{};
    for (final item in await store.pending()) {
      if (_closed || _paused) return;
      if (!_allowed(item) || waiting.contains(item.chatId)) continue;
      if (item.retryAt > _now) {
        waiting.add(item.chatId);
        continue;
      }
      try {
        final result = await _attempt(item, verify: true);
        if (result == null) {
          waiting.add(item.chatId);
        } else if (!_closed) {
          onDelivered();
        }
      } on VibicProblem catch (error) {
        if (error.status == 403 || error.status == 404) {
          _blocked.add(item.chatId);
          await _removeChat(item.chatId);
        }
        if (!_closed && !_canceled.contains(item.id)) onFailure(error);
        if (error.status == 401) {
          pause();
          return;
        }
      }
    }
    await _arm();
  });

  void _wake() {
    if (_closed || _scheduled || _paused) return;
    _scheduled = true;
    unawaited(
      drain()
          .catchError((Object error) {
            if (!_closed) onFailure(unavailable);
          })
          .whenComplete(() => _scheduled = false),
    );
  }

  void pause() {
    _paused = true;
    _timer?.cancel();
  }

  void resume() {
    _paused = false;
    _wake();
  }

  Future<void> cancel(String id) {
    _canceled.add(id);
    return _run(() async {
      try {
        await store.remove(id);
        await _arm();
      } finally {
        _canceled.remove(id);
      }
    });
  }

  Future<void> _removeChat(String chatId) async {
    for (final item in await store.pending()) {
      if (item.chatId == chatId) await store.remove(item.id);
    }
  }

  Future<void> permission(String chatId, bool allowed) {
    if (allowed) {
      _blocked.remove(chatId);
      return Future.value();
    }
    _blocked.add(chatId);
    return _run(() async {
      await _removeChat(chatId);
      await _arm();
    });
  }

  Future<void> close({required bool erase}) async {
    _closed = true;
    _timer?.cancel();
    await _tail;
    await store.close(erase: erase);
  }
}
