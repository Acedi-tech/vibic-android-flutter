import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibic_flutter_preview/photo_cache.dart';

void main() {
  final server = Uri.parse('https://photos.invalid/v2');
  late Directory root;
  late PhotoCache cache;
  late SecretKey key;
  late DateTime now;
  late int? free;
  final data = Uint8List.fromList(List.generate(32, (i) => i));
  setUp(() async {
    root = await Directory.systemTemp.createTemp('vibic-photo-');
    addTearDown(() => root.delete(recursive: true));
    now = DateTime.utc(2026, 12, 1);
    free = 1000;
    // Encrypted fixtures take 60 bytes each including nonce and tag.
    cache = PhotoCache(
      directory: () async => root,
      freeSpace: () async => free,
      now: () => now,
      limit: 230,
      reserve: 100,
    );
    key = await AesGcm.with256bits().newSecretKey();
    await cache.bind(server, 'one', key, reset: true);
  });
  List<File> files() =>
      root.listSync(recursive: true).whereType<File>().toList();
  test(
    'encrypted photo survives reopen, detects tampering and erases on logout',
    () async {
      await cache.write('sensitive-image-id', data);
      final file = files().single;
      expect(file.path, isNot(contains('sensitive-image-id')));
      expect(await file.length(), 60);
      expect(
        (await file.readAsBytes()).join(','),
        isNot(contains(data.join(','))),
      );
      cache.close();
      expect(await cache.read('sensitive-image-id'), isNull);
      await cache.bind(server, 'one', key, reset: false);
      expect(await cache.read('sensitive-image-id'), data);
      await file.writeAsBytes(List.filled(60, 0));
      expect(await cache.read('sensitive-image-id'), isNull);
      expect(files(), isEmpty);
      await cache.write('copy', data);
      await cache.erase(server);
      expect(files(), isEmpty);
      expect(await cache.read('copy'), isNull);
    },
  );
  test(
    'LRU uses actual encrypted bytes, last read and 30 day expiry',
    () async {
      for (final id in ['a', 'b', 'c']) {
        await cache.write(id, data);
        now = now.add(const Duration(minutes: 1));
      }
      expect(await cache.read('a'), data);
      now = now.add(const Duration(minutes: 1));
      await cache.write('d', data);
      expect(files(), hasLength(3));
      expect(await cache.read('b'), isNull);
      expect(await cache.read('a'), data);
      now = now.add(const Duration(days: 31));
      expect(await cache.read('a'), isNull);
      await cache.write('e', data);
      expect(files(), hasLength(1));
      expect(await cache.read('e'), data);
    },
  );
  test('no space or unknown free storage skips caching, clearing never touches originals', () async {
    for (final space in [null, 159]) {
      free = space;
      await cache.write('small', data);
      expect(files(), isEmpty);
    }
    free = 160;
    await cache.write('small', data);
    final original = await File('${files().single.parent.path}/original.jpg')
        .writeAsBytes(data);
    await cache.clear();
    expect(await original.readAsBytes(), data);
    expect(await cache.read('small'), isNull);
    await cache.write('small', data);
    await cache.bind(server, 'other', key, reset: true);
    expect(await cache.read('small'), isNull);
    expect(
      await FileSystemEntity.identical(files().single.path, original.path),
      isTrue,
    );
  });
}
