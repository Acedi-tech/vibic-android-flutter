import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/chat_realtime.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

http.Response _json(Object data, [int status = 200]) => http.Response(
  jsonEncode(data),
  status,
  headers: {'content-type': 'application/json'},
);
Future<VibicApi> _session(MockClientHandler handler) async {
  final uri = Uri.parse('https://api.invalid/v2');
  FlutterSecureStorage.setMockInitialValues({'vibic.refresh.$uri': 'test'});
  final api = VibicApi(
    baseUrl: uri,
    socketConnector: null,
    client: MockClient((r) async {
      if (r.url.path == '/v2/auth/refresh')
        return _json({
          'access_token': 'a',
          'refresh_token': 'b',
          'access_expires_at': '2099-01-01T00:00:00Z',
        });
      if (r.url.path == '/v2/me') return _json({'id': 'me'});
      return handler(r);
    }),
  );
  await api.restoreSession();
  return api;
}

const _url = 'https://storage.invalid/photo?signature=test';
const _target = {'url': _url, 'expires_at': '2099-01-01T00:00:00Z'};
const _put = {
  ..._target,
  'method': 'PUT',
  'headers': {'Content-Length': '3'},
};
const _document = MediaMetadata(MediaKind.document, fileName: 'Тест.pdf');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fails = throwsA(isA<VibicProblem>());
  test(
    'link rights checked again on each open, after revocation and on 403',
    () async {
      var calls = 0;
      final api = await _session((r) async {
        expect(r.url.path, '/v2/media/media-id/url');
        return ++calls == 1
            ? _json(_target)
            : _json({'code': 'media_blocked'}, 403);
      });
      final chat = ChatApi(api);
      expect(await chat.mediaUrl('media-id'), Uri.parse(_url));
      await expectLater(
        chat.mediaUrl('media-id'),
        throwsA(
          isA<VibicProblem>().having(
            (e) => e.message,
            'message',
            'Файл заблокирован',
          ),
        ),
      );
      await api.revokeRealtimeSession();
      await expectLater(chat.mediaUrl('media-id'), fails);
      expect(calls, 2);
    },
  );
  test('removing access discards an in-flight media link', () async {
    final started = Completer<void>();
    final response = Completer<http.Response>();
    final chat = ChatApi(
      await _session((r) async {
        started.complete();
        return response.future;
      }),
    );
    final link = chat.mediaUrl('media');
    await started.future;
    chat.observe(
      const RealtimeFrame('chat.removed', {
        'chat_id': 'c',
        'reason': 'self_left',
      }),
    );
    response.complete(_json(_target));
    await expectLater(link, fails);
  });
  test('expired links refreshed once and malformed links are never handed to players', () async {
    const old = {'url': _url, 'expires_at': '2000-01-01T00:00:00Z'};
    final queue = [
      old,
      _target,
      old,
      old,
      for (final v in [
        false,
        'http://storage.invalid',
        'https://user@storage.invalid',
        'https://storage.invalid/abc#frag',
      ])
        {..._target, 'url': v},
    ];
    final chat = ChatApi(await _session((r) async => _json(queue.removeAt(0))));
    expect(await chat.mediaUrl('a'), Uri.parse(_url));
    for (var i = 0; i < 5; i++) {
      await expectLater(chat.mediaUrl('a'), fails);
    }
    expect(queue, isEmpty);
  });
  test('size limits, name, duration, waveform, thumbnail and dimensions checked before POST', () {
    for (final kind in MediaKind.values) {
      final m = MediaMetadata(
        kind,
        fileName: 'file',
        durationMs: 1000,
        width: 640,
        height: 640,
      );
      final max = kind.mebibytes * 1024 * 1024;
      expect(m.request(max)['kind'], kind.wire);
      expect(() => m.request(max + 1), fails);
      expect(() => m.request(0), fails);
    }
    for (final m in const [
      MediaMetadata(MediaKind.document),
      MediaMetadata(MediaKind.document, fileName: '../local.dat'),
      MediaMetadata(
        MediaKind.videoNote,
        durationMs: 60001,
        width: 640,
        height: 640,
      ),
      MediaMetadata(
        MediaKind.videoNote,
        durationMs: 60000,
        width: 650,
        height: 650,
      ),
      MediaMetadata(MediaKind.voice, durationMs: 900001),
      MediaMetadata(MediaKind.voice, durationMs: 1000, waveform: [256]),
      MediaMetadata(MediaKind.image, thumbnailId: 'id'),
    ]) {
      expect(() => m.request(1), fails);
    }
    expect(
      const MediaMetadata(
        MediaKind.video,
        thumbnailId: 'frame',
      ).request(1)['thumbnail_media_id'],
      'frame',
    );
  });
  Future<File> sample() async {
    final dir = await Directory.systemTemp.createTemp('vibic-test-media-');
    addTearDown(() => dir.delete(recursive: true));
    return File('${dir.path}/temp').writeAsBytes([1, 2, 3]);
  }

  test('streamed document reopens exactly once on upload_incomplete, sends no bearer to storage', () async {
    var starts = 0, puts = 0, finishes = 0;
    final api = await _session((r) async {
      if (r.url.path == '/v2/media/uploads') {
        starts++;
        expect(jsonDecode(r.body), {
          'kind': 'document',
          'size': 3,
          'file_name': 'Тест.pdf',
        });
        return _json({'media_id': 'doc', 'upload': _put}, 201);
      }
      if (r.url.host == 'storage.invalid') {
        puts++;
        expect(r.method, 'PUT');
        expect(r.headers['authorization'], isNull);
        expect(r.bodyBytes, [1, 2, 3]);
        return http.Response('', 200);
      }
      expect(r.url.path, '/v2/media/doc/complete');
      if (++finishes == 1) return _json({'code': 'upload_incomplete'}, 409);
      return _json({
        'id': 'doc',
        'kind': 'document',
        'file_size': 3,
        'blocked': false,
      });
    });
    expect(await api.uploadFile(await sample(), _document), 'doc');
    expect([starts, puts, finishes], [1, 2, 2]);
  });
  test('bad signed headers, wrong completion id, blocked file or 422 never become attachments', () async {
    final file = await sample();
    final headers = [
      {'Content-Length': '1'},
      {'Authorization': 'unexpected'},
      {'Cookie': 'x'},
      {'Host': 'wrong'},
    ];
    final results = [
      _json({
        'id': 'wrong',
        'kind': 'document',
        'file_size': 3,
        'blocked': false,
      }),
      _json({'id': 'doc', 'kind': 'document', 'file_size': 3, 'blocked': true}),
      _json({'code': 'unsupported_file_type'}, 422),
    ];
    var puts = 0;
    final api = await _session((r) async {
      if (r.url.path == '/v2/media/uploads')
        return _json({
          'media_id': 'doc',
          'upload': {
            ..._put,
            if (headers.isNotEmpty) 'headers': headers.removeAt(0),
          },
        }, 201);
      if (r.url.host == 'storage.invalid') {
        puts++;
        return http.Response('', 200);
      }
      return results.removeAt(0);
    });
    for (var i = 0; i < 7; i++) {
      await expectLater(api.uploadFile(file, _document), fails);
    }
    expect(puts, 3);
    expect(results, isEmpty);
  });
  test('session loss during PUT prevents completion', () async {
    final file = await sample();
    late VibicApi api;
    api = await _session((r) async {
      if (r.url.path == '/v2/media/uploads')
        return _json({'media_id': 'doc', 'upload': _put}, 201);
      expect(r.url.host, 'storage.invalid');
      await api.revokeRealtimeSession();
      return http.Response('', 200);
    });
    await expectLater(api.uploadFile(file, _document), fails);
    expect(api.activeSession, isNull);
  });
}
