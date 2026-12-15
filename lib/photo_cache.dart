import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hashing;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Stores only encrypted copies, never storage URLs, originals or message data.
/// The caller must obtain fresh media authorization even before a cache hit.
class PhotoCache {
  PhotoCache({
    this.directory = getTemporaryDirectory,
    this.freeSpace = _available,
    this.limit = 1024 * 1024 * 1024,
    this.reserve = 512 * 1024 * 1024,
    this.now = DateTime.now,
  });

  final Future<Directory> Function() directory;
  final Future<int?> Function() freeSpace;
  final int limit, reserve;
  final DateTime Function() now;
  static const maxPhoto = 10 * 1024 * 1024;
  static const _age = Duration(days: 30);
  static final _cipher = AesGcm.with256bits();

  static Future<int?> _available() =>
      const MethodChannel('vibic/media').invokeMethod<int>('freeBytes');

  static String _hash(String input) =>
      hashing.sha256.convert(utf8.encode(input)).toString();

  Future<void> _queue = Future.value();
  Directory? _folder;
  SecretKey? _key;
  String? _scope;
  int _revision = 0;

  Future<T?> _serial<T>(Future<T> Function() action) {
    final result = _queue.then<T?>((_) async {
      try {
        return await action();
      } catch (_) {
        // A missing cache, a full volume or a locked key is a cache miss.
        return null;
      }
    });
    _queue = result.then<void>((_) {});
    return result;
  }

  Future<Directory> _root(Uri server) async => Directory(
    '${(await directory()).path}/vibic-photos-v1-${_hash(server.toString())}',
  );

  Future<void> bind(
    Uri server,
    String scope,
    SecretKey key, {
    required bool reset,
  }) async {
    close();
    final revision = _revision;
    await _serial(() async {
      final dir = await _root(server);
      await dir.create(recursive: true);
      await _prune(dir, reset: reset);
      if (_revision == revision) {
        _folder = dir;
        _scope = scope;
        _key = key;
      }
    });
  }

  void close() {
    _revision++;
    _key = null;
    _folder = null;
    _scope = null;
  }

  Future<void> erase(Uri server) async {
    close();
    await _serial(() async => _prune(await _root(server), reset: true));
  }

  Future<void> clear() async {
    _revision++;
    final dir = _folder;
    if (dir != null) await _serial(() => _prune(dir, reset: true));
  }

  Future<bool> _prune(
    Directory dir, {
    bool reset = false,
    int extra = 0,
  }) async {
    if (!await dir.exists()) return false;
    final keep = <(File, FileStat)>[];
    var total = extra;
    final cutoff = now().subtract(_age);
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is! File ||
          !RegExp(r'^[0-9a-f]{64}\.box$').hasMatch(entry.uri.pathSegments.last))
        continue;
      final stat = await entry.stat();
      if (reset || stat.modified.isBefore(cutoff)) {
        await entry.delete();
      } else {
        total += stat.size;
        keep.add((entry, stat));
      }
    }
    if (total > limit) {
      keep.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      for (final item in keep) {
        if (total <= limit * 4 ~/ 5) break;
        await item.$1.delete();
        total -= item.$2.size;
      }
    }
    return total <= limit;
  }

  Future<Uint8List?> read(String id) {
    final revision = _revision;
    return _serial<Uint8List?>(() async {
      final dir = _folder, key = _key;
      if (dir == null || key == null || revision != _revision) return null;
      final tag = _hash('photo/$_scope/$id');
      final file = File('${dir.path}/$tag.box');
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file)
        return null;
      try {
        final stat = await file.stat();
        if (stat.modified.isBefore(now().subtract(_age)) ||
            stat.size >
                maxPhoto +
                    _cipher.nonceLength +
                    _cipher.macAlgorithm.macLength) {
          await file.delete();
          return null;
        }
        final box = SecretBox.fromConcatenation(
          await file.readAsBytes(),
          nonceLength: _cipher.nonceLength,
          macLength: _cipher.macAlgorithm.macLength,
        );
        final bytes = await _cipher.decrypt(
          box,
          secretKey: key,
          aad: utf8.encode('photo/$tag'),
        );
        await file.setLastModified(now());
        return revision == _revision ? Uint8List.fromList(bytes) : null;
      } catch (_) {
        if (await file.exists()) await file.delete();
        return null;
      }
    });
  }

  Future<void> write(String id, Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > maxPhoto) return;
    final revision = _revision;
    await _serial(() async {
      final dir = _folder, key = _key;
      if (dir == null || key == null || revision != _revision) return;
      final tag = _hash('photo/$_scope/$id');
      final file = File('${dir.path}/$tag.box');
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.notFound)
        return;
      final size =
          bytes.length + _cipher.nonceLength + _cipher.macAlgorithm.macLength;
      if (size > limit || (await freeSpace() ?? 0) < reserve + size) return;
      final encrypted = await _cipher.encrypt(
        bytes,
        secretKey: key,
        aad: utf8.encode('photo/$tag'),
      );
      final data = encrypted.concatenation();
      if (revision != _revision || !await _prune(dir, extra: data.length))
        return;
      if (revision != _revision ||
          (await freeSpace() ?? 0) < reserve + data.length)
        return;
      await file.writeAsBytes(data);
      await file.setLastModified(now());
    });
  }
}
