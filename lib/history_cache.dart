import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashing;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';

import 'demo_chats.dart';
import 'photo_cache.dart';

class HistoryWindow {
  const HistoryWindow(
    this.messages, {
    required this.eventSeq,
    required this.hasOlder,
    required this.hasNewer,
  });
  final List<PreviewMessage> messages;
  final int eventSeq;
  final bool hasOlder;
  final bool hasNewer;
}

typedef _Header = ({int cursor, int cleared, String handle});

/// One continuous server window per conversation. Never joins disjoint pages.
/// Cached data cannot establish membership or authenticate an offline session.
class HistoryCache {
  HistoryCache({
    this.photos,
    this.factory,
    this.directory,
    this.keys = const FlutterSecureStorage(),
    this.onError,
  });
  final PhotoCache? photos;
  final DatabaseFactory? factory;
  final String? directory;
  final FlutterSecureStorage keys;
  final void Function()? onError;
  static const maxChats = 32;
  static const maxMessages = 150;
  static const _ios = IOSOptions(
    accessibility: KeychainAccessibility.unlocked_this_device,
  );
  static final _cipher = AesGcm.with256bits();
  final _entries = <String, _Header>{};
  final _allowed = <String>{};
  final _removed = <String>{};
  final _required = <String, int>{};
  final _cleared = <String, int>{};
  Database? _db;
  SecretKey? _key;
  String? _scope;
  int _generation = 0;
  Future<void> _tail = Future.value();

  Set<String> get savedIds => _entries.keys.toSet();

  // Keep reads, writes and erasure ordered, including across account switches.
  Future<T?> _run<T>(Future<T> Function() action, {bool barrier = false}) {
    final generation = _generation;
    final future = _tail.then<T?>((_) async {
      if (!barrier && generation != _generation) return null;
      try {
        final value = await action();
        return generation == _generation ? value : null;
      } catch (_) {
        // A cache failure must not turn a successful network operation into
        // an error, or allow another read from possibly stale in-memory state.
        _allowed.clear();
        _key = null;
        onError?.call();
        return null;
      }
    });
    _tail = future.then<void>((_) {});
    return future;
  }

  static String _digest(String value) =>
      hashing.sha256.convert(utf8.encode(value)).toString();
  static String _keyName(Uri server) =>
      'vibic.history.v1.${_digest(server.toString())}';
  Future<String> _path(Uri server) async {
    final dir =
        directory ?? await (factory ?? databaseFactory).getDatabasesPath();
    return '$dir/${_keyName(server)}.db';
  }

  Future<void> bind(Uri server, String account) async {
    if (account.isEmpty) throw ArgumentError('Empty account');
    _generation++;
    await _run(() async {
      await _detach();
      final scope = _digest(jsonEncode([server.toString(), account]));
      final db = await (factory ?? databaseFactory).openDatabase(
        await _path(server),
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) => db.execute(
            'CREATE TABLE windows(position INTEGER PRIMARY KEY AUTOINCREMENT, handle TEXT UNIQUE NOT NULL, header BLOB NOT NULL, body BLOB NOT NULL)',
          ),
        ),
      );
      _db = db;
      _scope = scope;
      final name = _keyName(server);
      final stored = await keys.read(key: name, iOptions: _ios);
      final reset = stored == null || !stored.startsWith('$scope.');
      if (reset) {
        // This client supports one active account per endpoint.
        await db.delete('windows');
        final key = await _cipher.newSecretKey();
        await keys.write(
          key: name,
          value: '$scope.${base64Encode(await key.extractBytes())}',
          iOptions: _ios,
        );
        _key = key;
      } else {
        _key = SecretKey(base64Decode(stored.substring(scope.length + 1)));
      }
      await photos?.bind(server, scope, _key!, reset: reset);
      for (final row in await db.query(
        'windows',
        columns: ['handle', 'header'],
        orderBy: 'position',
      )) {
        final handle = row['handle'] as String;
        try {
          final fields = await _unseal(
            row['header'] as Uint8List,
            'header/$handle',
          ) as List;
          final id = fields[0] as String;
          if (_handle(id) != handle) throw const FormatException();
          _entries[id] = (
            cursor: fields[1] as int,
            cleared: fields[2] as int,
            handle: handle,
          );
        } catch (_) {
          await db.delete('windows', where: 'handle=?', whereArgs: [handle]);
          onError?.call();
        }
      }
    });
  }

  String _handle(String id) => _digest('$_scope/$id');
  Future<Uint8List> _seal(Object value, String tag) async {
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode(value)),
      secretKey: _key!,
      aad: utf8.encode('v1/$_scope/$tag'),
    );
    return box.concatenation();
  }

  Future<dynamic> _unseal(Uint8List bytes, String tag) async {
    final box = SecretBox.fromConcatenation(
      bytes,
      nonceLength: _cipher.nonceLength,
      macLength: _cipher.macAlgorithm.macLength,
    );
    final plain = await _cipher.decrypt(
      box,
      secretKey: _key!,
      aad: utf8.encode('v1/$_scope/$tag'),
    );
    return jsonDecode(utf8.decode(plain));
  }

  /// Only a fresh authenticated response may regrant access after removal.
  Future<void> confirm(PreviewChat chat) async {
    final id = chat.serverId;
    if (id == null || _key == null) return;
    if (chat.isGuest) {
      await revoke(id);
      return;
    }
    _allowed.add(id);
    _removed.remove(id);
    await advance(id, event: chat.lastEventSeq, cleared: chat.clearedSeq);
  }

  void suspend(String id) => _allowed.remove(id);

  Future<void> advance(String id, {int? event, int? cleared}) async {
    if (_key == null) return;
    _required[id] = math.max(_required[id] ?? 0, event ?? 0);
    _cleared[id] = math.max(_cleared[id] ?? 0, cleared ?? 0);
    if (!_entries.containsKey(id)) return;
    await _run(() async {
      final saved = _entries[id];
      if (saved != null &&
          (saved.cursor < _required[id]! || saved.cleared < _cleared[id]!)) {
        // An edit or deletion may target any old message. Invalidate until
        // the current open view has actually reconciled through this event.
        await _drop(id);
      }
    });
  }

  Future<void> invalidateWindow(String id) async {
    suspend(id);
    await _run(() => _drop(id));
  }

  Future<void> revoke(String id) async {
    _removed.add(id);
    _allowed.remove(id);
    await _run(() => _drop(id));
  }

  Future<void> _drop(String id) async {
    final saved = _entries.remove(id);
    if (saved != null)
      await _db!.delete(
        'windows',
        where: 'handle=?',
        whereArgs: [saved.handle],
      );
  }

  bool _canUse(String id, int cursor, int cleared) =>
      _key != null &&
      _allowed.contains(id) &&
      !_removed.contains(id) &&
      cursor >= (_required[id] ?? 0) &&
      cleared >= (_cleared[id] ?? 0);

  Future<void> save(
    String id,
    HistoryWindow window, {
    required int cleared,
  }) async {
    final cursor = window.eventSeq;
    if (!_canUse(id, cursor, cleared)) return;
    final start = math.max(0, window.messages.length - maxMessages);
    final slice = window.messages.sublist(start);
    var seq = cleared;
    final ids = <String>{};
    for (final m in slice) {
      if (m.serverId == null ||
          !ids.add(m.serverId!) ||
          (m.serverSeq ?? 0) <= seq ||
          (m.serverEventSeq ?? 0) > cursor)
        return;
      seq = m.serverSeq!;
    }
    await _run(() async {
      if (!_canUse(id, cursor, cleared) || (_entries[id]?.cursor ?? 0) > cursor)
        return;
      if (slice.isEmpty) {
        await _drop(id);
        return;
      }
      final handle = _handle(id);
      final header = await _seal([id, cursor, cleared], 'header/$handle');
      final payload = await _seal([
        window.hasOlder || start > 0,
        window.hasNewer,
        slice.map(_encodeMessage).toList(),
      ], 'body/$handle/$cursor/$cleared');
      if (!_canUse(id, cursor, cleared)) return;
      final db = _db!;
      await db.insert('windows', {
        'handle': handle,
        'header': header,
        'body': payload,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      _entries.remove(id);
      _entries[id] = (handle: handle, cursor: cursor, cleared: cleared);
      if (!_canUse(id, cursor, cleared)) {
        await _drop(id);
        return;
      }
      while (_entries.length > maxChats) {
        await _drop(_entries.keys.first);
      }
    });
  }

  Future<HistoryWindow?> restore(
    String id, {
    required int minimumEvent,
    required int cleared,
  }) => _run<HistoryWindow?>(() async {
    final h = _entries[id];
    if (h == null ||
        h.cursor < minimumEvent ||
        h.cleared < cleared ||
        !_canUse(id, h.cursor, h.cleared))
      return null;
    final row = (await _db!.query(
      'windows',
      columns: ['body'],
      where: 'handle=?',
      whereArgs: [h.handle],
    )).single;
    try {
      final parts = await _unseal(
        row['body'] as Uint8List,
        'body/${h.handle}/${h.cursor}/${h.cleared}',
      ) as List;
      if (!_canUse(id, h.cursor, h.cleared)) return null;
      return HistoryWindow(
        (parts[2] as List).map((item) => _decodeMessage(item as List)).toList(),
        eventSeq: h.cursor,
        hasOlder: parts[0] as bool,
        hasNewer: parts[1] as bool,
      );
    } catch (_) {
      await _drop(id);
      onError?.call();
      return null;
    }
  });

  // Explicit allowlist: never cache signed URLs, original files or local paths.
  static List<Object?> _encodeMessage(PreviewMessage m) => [
    m.serverId,
    m.serverSeq,
    m.serverEventSeq,
    m.type.name,
    m.content,
    m.time,
    m.outgoing,
    m.read,
    m.createdAt?.millisecondsSinceEpoch,
    m.forwardedFrom,
    m.mediaId,
    m.duration?.inMilliseconds,
    m.waveform,
    m.canForward,
    m.thumbnailId,
  ];
  static PreviewMessage _decodeMessage(List fields) => PreviewMessage(
    fields[4] as String,
    fields[5] as String,
    serverId: fields[0] as String,
    serverSeq: fields[1] as int,
    serverEventSeq: fields[2] as int?,
    type: MessageType.values.byName(fields[3] as String),
    outgoing: fields[6] as bool,
    read: fields[7] as bool,
    createdAt: fields[8] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(fields[8] as int),
    forwardedFrom: fields[9] as String?,
    canForward: fields.length > 13 && fields[13] == true,
    mediaId: fields[10] as String?,
    thumbnailId: fields.length > 14 ? fields[14] as String? : null,
    duration: fields[11] == null
        ? null
        : Duration(milliseconds: fields[11] as int),
    waveform: (fields[12] as List)
        .cast<num>()
        .map((n) => n.toDouble())
        .toList(),
  );

  Future<void> _detach() async {
    final db = _db;
    photos?.close();
    _db = null;
    _key = null;
    _scope = null;
    _allowed.clear();
    _removed.clear();
    _entries.clear();
    _required.clear();
    _cleared.clear();
    await db?.close();
  }

  Future<void> close() async {
    _generation++;
    await _run(_detach);
  }

  Future<void> erase(Uri server) async {
    _generation++;
    _allowed.clear();
    await _run(() async {
      try {
        await _detach();
        await photos?.erase(server);
        await (factory ?? databaseFactory).deleteDatabase(await _path(server));
      } finally {
        await keys.delete(key: _keyName(server), iOptions: _ios);
      }
    }, barrier: true);
  }
}
