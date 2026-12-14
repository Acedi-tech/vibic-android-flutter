import 'dart:async';
import 'dart:math' as math;

import 'vibic_api.dart';

/// The last displayed message can be ahead of the last HTTP acknowledgement.
/// Only the server (including updates from another device) confirms a cursor.
class ChatReadCursor {
  ChatReadCursor(this._confirmed, this._send) : _shown = _confirmed;

  final Future<void> Function(int) _send;
  int _confirmed;
  int _shown;
  int? _inFlight;
  Timer? _cooldown;
  bool _closed = false;

  int get confirmed => _confirmed;

  void confirm(int seq) => _confirmed = math.max(seq, _confirmed);

  void show(int seq) {
    if (_closed || seq <= _shown) return;
    _shown = seq;
    retry();
  }

  void retry() {
    if (_closed ||
        _cooldown != null ||
        _inFlight != null ||
        _shown <= _confirmed)
      return;
    final seq = _shown;
    _cooldown = Timer(const Duration(seconds: 1), () {
      _cooldown = null;
      if (_shown > seq) retry();
    });
    unawaited(_post(_shown));
  }

  Future<void> _post(int seq) async {
    _inFlight = seq;
    try {
      await _send(seq);
      confirm(seq);
    } on VibicProblem catch (error) {
      if (error.status == 401 || error.status == 403 || error.status == 404) {
        close(flush: false);
      }
      // A failed acknowledgement is retried on sync or further scrolling.
    } finally {
      _inFlight = null;
      if (_shown > seq) retry();
    }
  }

  void close({required bool flush}) {
    if (_closed) return;
    _closed = true;
    _cooldown?.cancel();
    if (flush && _shown > _confirmed && _shown > (_inFlight ?? 0)) {
      unawaited(_post(_shown));
    }
  }
}
