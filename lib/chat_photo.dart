import 'dart:async';
import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'vibic_api.dart';

/// A single native monitor shared by the visible previews. Start closed on each
/// subscription, including devices where the platform channel is unavailable.
class PhotoNetwork extends ChangeNotifier {
  PhotoNetwork({Stream<bool>? network}) : _source = network;
  final Stream<bool>? _source;
  StreamSubscription<bool>? _subscription;
  bool _wifi = false;
  bool get wifi => _wifi;

  void _changed(bool value) {
    if (value == _wifi) return;
    _wifi = value;
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _subscription ??=
        (_source ??
                const EventChannel('vibic/wifi')
                    .receiveBroadcastStream()
                    .cast<bool>())
            .listen(
              _changed,
              onError: (Object _) => _changed(false),
              onDone: () => _changed(false),
            );
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      unawaited(_subscription?.cancel());
      _subscription = null;
      _wifi = false;
    }
  }
}

class PhotoLoader {
  PhotoLoader(this.api, this.authorize, {PhotoNetwork? network})
    : network = network ?? PhotoNetwork();
  final VibicApi api;
  final Future<Uri> Function(String id) authorize;
  final PhotoNetwork network;
  final revision = ValueNotifier(0);
  final _waiting = Queue<Completer<void>>();
  int _busy = 0;

  void invalidate() => revision.value++;
  Future<Uint8List> load(
    String id, {
    required bool manual,
    Future<void>? cancelled,
  }) async {
    final session = api.sessionGeneration;
    final initial = revision.value;
    final abort = Completer<void>();
    void stop() {
      if (!abort.isCompleted) abort.complete();
    }

    void networkChange() {
      if (!network.wifi) stop();
    }

    void check() {
      if (abort.isCompleted ||
          (!manual && !network.wifi) ||
          api.sessionGeneration != session ||
          api.sessionExpired.value ||
          revision.value != initial) {
        throw const VibicProblem('Загрузка фото отменена.');
      }
    }

    var acquired = false;
    api.sessionExpired.addListener(stop);
    revision.addListener(stop);
    if (!manual) network.addListener(networkChange);
    unawaited(cancelled?.then((_) => stop()));
    try {
      check();
      if (!manual) {
        if (_busy == 2) {
          final slot = Completer<void>();
          _waiting.addLast(slot);
          await Future.any([slot.future, abort.future]);
          if (!slot.isCompleted) {
            _waiting.remove(slot);
            check();
          }
        } else {
          _busy++;
        }
        acquired = true;
        check();
      }
      final uri = await authorize(id);
      check();
      final cache = api.historyCache?.photos;
      final cached = await cache?.read(id);
      check();
      if (cached != null) return cached;
      final bytes = await api.downloadPhoto(uri, abort.future);
      check();
      if (cache != null) unawaited(cache.write(id, bytes));
      return bytes;
    } finally {
      if (acquired) {
        if (_waiting.isEmpty) {
          _busy--;
        } else {
          _waiting.removeFirst().complete();
        }
      }
      api.sessionExpired.removeListener(stop);
      revision.removeListener(stop);
      if (!manual) network.removeListener(networkChange);
    }
  }
}

class ChatPhoto extends StatefulWidget {
  const ChatPhoto({
    required this.id,
    required this.loader,
    required this.fit,
    required this.semanticLabel,
    required this.fallback,
    this.manual = false,
    super.key,
  });
  final String id;
  final PhotoLoader loader;
  final BoxFit fit;
  final bool manual;
  final String semanticLabel;
  final Widget fallback;
  @override
  State<ChatPhoto> createState() => _ChatPhotoState();
}

class _ChatPhotoState extends State<ChatPhoto> {
  Completer<void>? _pending;
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  void _watch() {
    widget.loader.revision.addListener(_reset);
    widget.loader.api.sessionExpired.addListener(_reset);
    if (!widget.manual) widget.loader.network.addListener(_start);
    _start();
  }

  void _reset() {
    _pending?.complete();
    _pending = null;
    if (mounted) setState(() => _bytes = null);
    if (!widget.manual) _start();
  }

  void _stop(ChatPhoto photo) {
    photo.loader.revision.removeListener(_reset);
    photo.loader.api.sessionExpired.removeListener(_reset);
    if (!photo.manual) photo.loader.network.removeListener(_start);
    _pending?.complete();
    _pending = null;
    _bytes = null;
  }

  void _start() {
    if (!widget.manual && !widget.loader.network.wifi) {
      _pending?.complete();
      _pending = null;
      return;
    }
    if (_pending != null ||
        _bytes != null ||
        widget.loader.api.sessionExpired.value)
      return;
    final token = _pending = Completer<void>();
    unawaited(_load(token));
  }

  Future<void> _load(Completer<void> token) async {
    try {
      final bytes = await widget.loader.load(
        widget.id,
        manual: widget.manual,
        cancelled: token.future,
      );
      if (mounted && !token.isCompleted) setState(() => _bytes = bytes);
    } on VibicProblem {
      // Keep the same placeholder. Opening the viewer is an explicit retry.
    } finally {
      if (identical(token, _pending)) _pending = null;
    }
  }

  @override
  void didUpdateWidget(ChatPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loader != oldWidget.loader ||
        widget.id != oldWidget.id ||
        widget.manual != oldWidget.manual) {
      _stop(oldWidget);
      _watch();
    }
  }

  @override
  void dispose() {
    _stop(widget);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = _bytes;
    if (data == null) return widget.fallback;
    return Image.memory(
      data,
      fit: widget.fit,
      semanticLabel: widget.semanticLabel,
      errorBuilder: (_, _, _) => widget.fallback,
    );
  }
}
