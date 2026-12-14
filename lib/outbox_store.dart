import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashing;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';

/// Only random request IDs and insertion order are visible to SQLite.
/// All other fields, including the destination, are authenticated together.
class PendingText {
  const PendingText(
    this.id,
    this.chatId,
    this.text, {
    this.attempts = 0,
    this.retryAt = 0,
  });
  final String id;
  final String chatId;
  final String text;
  final int attempts;
  final int retryAt;

  Map<String, dynamic> get body => {'type': 'text', 'content': text};
  PendingText delayUntil(int milliseconds) => PendingText(
    id,
    chatId,
    text,
    attempts: attempts + 1,
    retryAt: milliseconds,
  );
}

class OutboxStore {
  OutboxStore._(this._db, this._keys, this._scope, this._secret);
  final Database _db;
  final FlutterSecureStorage _keys;
  final String _scope;
  final SecretKey _secret;
  static final _cipher = AesGcm.with256bits();
  static const _ios = IOSOptions(
    accessibility: KeychainAccessibility.unlocked_this_device,
  );

  static Future<OutboxStore> open({
    required Uri server,
    required String account,
    FlutterSecureStorage keys = const FlutterSecureStorage(),
    DatabaseFactory? factory,
    String? directory,
  }) async {
    if (account.isEmpty || server.host.isEmpty)
      throw ArgumentError('Missing account scope');
    final scope = hashing.sha256
        .convert(utf8.encode(jsonEncode([server.toString(), account])))
        .toString();
    final driver = factory ?? databaseFactory;
    final path = directory ?? await driver.getDatabasesPath();
    final db = await driver.openDatabase(
      '$path/vibic-outbox-$scope.db',
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) => db.execute(
          'CREATE TABLE pending (position INTEGER PRIMARY KEY AUTOINCREMENT, request TEXT NOT NULL UNIQUE, encrypted BLOB NOT NULL)',
        ),
      ),
    );
    try {
      final name = 'vibic.outbox.key.$scope';
      final encoded = await keys.read(key: name, iOptions: _ios);
      final SecretKey secret;
      if (encoded == null) {
        if ((await db.query(
          'pending',
          columns: ['position'],
          limit: 1,
        )).isNotEmpty) {
          throw StateError('Outbox key unavailable');
        }
        secret = await _cipher.newSecretKey();
        await keys.write(
          key: name,
          value: base64Encode(await secret.extractBytes()),
          iOptions: _ios,
        );
      } else {
        secret = SecretKey(base64Decode(encoded));
      }
      return OutboxStore._(db, keys, scope, secret);
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  List<int> _aad(String id) => utf8.encode('v1/$_scope/$id');

  Future<Uint8List> _encode(PendingText entry) async {
    final box = await _cipher.encrypt(
      utf8.encode(
        jsonEncode([entry.chatId, entry.text, entry.attempts, entry.retryAt]),
      ),
      secretKey: _secret,
      aad: _aad(entry.id),
    );
    return box.concatenation();
  }

  Future<PendingText> _decode(Map<String, Object?> row) async {
    final id = row['request'] as String;
    final box = SecretBox.fromConcatenation(
      row['encrypted'] as Uint8List,
      nonceLength: _cipher.nonceLength,
      macLength: _cipher.macAlgorithm.macLength,
    );
    final bytes = await _cipher.decrypt(box, secretKey: _secret, aad: _aad(id));
    final values = jsonDecode(utf8.decode(bytes)) as List;
    return PendingText(
      id,
      values[0] as String,
      values[1] as String,
      attempts: values[2] as int,
      retryAt: values[3] as int,
    );
  }

  Future<List<PendingText>> pending() async {
    final rows = await _db.query('pending', orderBy: 'position');
    return Future.wait(rows.map(_decode));
  }

  Future<void> add(PendingText entry) async {
    final bytes = await _encode(entry);
    await _db.insert('pending', {'request': entry.id, 'encrypted': bytes});
  }

  Future<void> defer(PendingText entry) async {
    // Never recreate a row canceled while the network call was running.
    final bytes = await _encode(entry);
    await _db.update(
      'pending',
      {'encrypted': bytes},
      where: 'request = ?',
      whereArgs: [entry.id],
    );
  }

  Future<void> remove(String id) async {
    await _db.delete('pending', where: 'request = ?', whereArgs: [id]);
  }

  Future<void> close({bool erase = false}) async {
    try {
      if (erase) {
        try {
          await _db.delete('pending');
        } finally {
          await _keys.delete(key: 'vibic.outbox.key.$_scope', iOptions: _ios);
        }
      }
    } finally {
      await _db.close();
    }
  }
}
