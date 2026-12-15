import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vibic_flutter_preview/chat_api.dart';
import 'package:vibic_flutter_preview/chat_photo.dart';
import 'package:vibic_flutter_preview/chat_playback.dart';
import 'package:vibic_flutter_preview/chat_realtime.dart';
import 'package:vibic_flutter_preview/chat_upload.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';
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
  test('preview requires Wi-Fi even after resolving the URL, manual download works on cellular', () async {
    final transport = StreamController<bool>.broadcast(sync: true);
    final network = PhotoNetwork(network: transport.stream);
    void listen() {}
    network.addListener(listen);
    addTearDown(() async {
      network.removeListener(listen);
      await transport.close();
    });
    var gets = 0, checks = 0;
    final granted = Completer<Uri>();
    final api = await _session((r) async {
      expect(r.headers['authorization'], isNull);
      expect(r.followRedirects, isFalse);
      expect(r.url.toString(), _url);
      gets++;
      return http.Response.bytes([1, 2, 3], 200);
    });
    final loader = PhotoLoader(api, (id) async {
      checks++;
      return granted.future;
    }, network: network);
    await expectLater(loader.load('pic', manual: false), fails);
    expect(checks, 0);
    transport.add(true);
    final pending = loader.load('pic', manual: false);
    expect(checks, 1);
    transport.add(false);
    granted.complete(Uri.parse(_url));
    await expectLater(pending, fails);
    expect(gets, 0);
    expect(await loader.load('pic', manual: true), [1, 2, 3]);
    transport.add(true);
    expect(await loader.load('pic', manual: false), [1, 2, 3]);
    expect([checks, gets], [3, 2]);
  });

  test(
    'revocation while fetching a photo discards bytes and redirects never open',
    () async {
      final started = Completer<void>(), response = Completer<http.Response>();
      var calls = 0;
      final api = await _session((r) async {
        calls++;
        if (calls == 1) {
          started.complete();
          return response.future;
        }
        return http.Response(
          '',
          302,
          headers: {'location': 'https://elsewhere.invalid'},
        );
      });
      final loader = PhotoLoader(api, (_) async => Uri.parse(_url));
      final pending = loader.load('pic', manual: true);
      await started.future;
      loader.invalidate();
      response.complete(http.Response.bytes([1], 200));
      await expectLater(pending, fails);
      await expectLater(loader.load('pic', manual: true), fails);
      expect(calls, 2);
    },
  );

  test(
    'pausing while resolving a voice URL never starts a player in background',
    () async {
      final resolving = Completer<void>();
      final link = Completer<Uri>();
      var errors = 0;
      final playback = ChatPlayback(
        onError: () {
          errors++;
        },
        loadMedia: (id) async {
          resolving.complete();
          return link.future;
        },
      );
      addTearDown(playback.dispose);
      final pending = playback.toggle(
        const PreviewMessage(
          'note',
          '11:02',
          type: MessageType.voice,
          mediaId: 'note',
        ),
      );
      await resolving.future;
      await playback.pause();
      link.complete(Uri.parse(_url));
      await pending;
      expect(playback.active, isNull);
      expect(errors, 0);
      expect(playback.playing, isFalse);
    },
  );

  test('queued previews stop on network change before more authorization or storage calls', () async {
    final transport = StreamController<bool>.broadcast(sync: true);
    final network = PhotoNetwork(network: transport.stream);
    void listen() {}
    network.addListener(listen);
    addTearDown(() async {
      network.removeListener(listen);
      await transport.close();
    });
    final gates = [Completer<Uri>(), Completer<Uri>()];
    var checks = 0;
    final api = await _session(
      (r) async => throw StateError('Storage must not be reached'),
    );
    final loader = PhotoLoader(
      api,
      (id) => gates[checks++].future,
      network: network,
    );
    transport.add(true);
    final requests = List.generate(
      8,
      (i) => expectLater(loader.load('photo-$i', manual: false), fails),
    );
    expect(checks, 2);
    transport.add(false);
    for (final gate in gates) {
      gate.complete(Uri.parse(_url));
    }
    await Future.wait(requests);
    expect(checks, 2);
  });

  Future<File> sample() async {
    final dir = await Directory.systemTemp.createTemp('vibic-test-media-');
    addTearDown(() => dir.delete(recursive: true));
    return File('${dir.path}/temp').writeAsBytes([1, 2, 3]);
  }

  PreviewMessage recording(File file, {int ms = 1403}) => PreviewMessage(
    '0:01',
    '11:32',
    type: MessageType.voice,
    outgoing: true,
    duration: Duration(milliseconds: ms),
    mediaPath: file.path,
    waveform: const [0, 0.5, 1],
  );
  const completed = {
    'id': 'clip',
    'kind': 'voice',
    'blocked': false,
    'file_size': 3,
  };
  test('voice delivery attaches one completed clip and retries only the D5 request', () async {
    final file = await sample();
    final calls = <String>[];
    String? original;
    final api = await _session((r) async {
      calls.add(r.url.path);
      if (r.url.path == '/v2/media/uploads') {
        expect(jsonDecode(r.body), {
          'kind': 'voice',
          'duration_ms': 1403,
          'size': 3,
          'waveform': [0, 128, 255],
        });
        return _json({'media_id': 'clip', 'upload': _put}, 201);
      }
      if (r.method == 'PUT') {
        expect(r.headers['authorization'], isNull);
        expect(r.bodyBytes, [1, 2, 3]);
        return http.Response('', 200);
      }
      if (r.url.path == '/v2/media/clip/complete') return _json(completed);
      expect(r.url.path, '/v2/chats/c/messages');
      final id = jsonDecode(r.body)['client_message_id'];
      expect(id, isA<String>().having((e) => e.length, 'UUID length', 36));
      expect(jsonDecode(r.body), {
        'client_message_id': id,
        'type': 'voice',
        'attachments': [
          {'media_id': 'clip'},
        ],
      });
      if (original == null) {
        original = r.body;
        throw http.ClientException('lost response');
      }
      expect(r.body, original);
      return _json({
        'id': 'm',
        'seq': 1,
        'chat_id': 'c',
        'type': 'voice',
        'is_mine': true,
        'attachments': [
          {
            ...completed,
            'duration_ms': 1403,
            'waveform': [0, 128, 255],
          },
        ],
      });
    });
    final message = await ChatUpload(
      ChatApi(api),
      'c',
    ).sendRecording(recording(file));
    expect(message.mediaId, 'clip');
    expect(message.duration, const Duration(milliseconds: 1403));
    expect(message.mediaPath, isNull);
    expect(message.waveform, [0, 128 / 255, 1]);
    expect(calls, [
      '/v2/media/uploads',
      '/photo',
      '/v2/media/clip/complete',
      '/v2/chats/c/messages',
      '/v2/chats/c/messages',
    ]);
    expect(await file.exists(), isFalse);
  });
  for (final stop in [
    'start',
    'presign',
    'put',
    'complete',
    'blocked',
    'conflict',
    'duration',
    'session',
  ]) {
    test(
      'voice stops at $stop without publishing again or keeping a temporary file',
      () async {
        final file = await sample();
        late ChatUpload upload;
        var calls = 0;
        final api = await _session((r) async {
          calls++;
          if (r.url.path == '/v2/media/uploads') {
            if (stop == 'presign') upload.cancel();
            return _json({'media_id': 'clip', 'upload': _put}, 201);
          }
          if (r.method == 'PUT') {
            if (stop == 'put') upload.cancel();
            return http.Response('', 200);
          }
          if (r.url.path == '/v2/media/clip/complete') {
            if (stop == 'complete') upload.cancel();
            return _json({...completed, 'blocked': stop == 'blocked'});
          }
          return _json({'code': 'idempotency_conflict'}, 409);
        });
        upload = ChatUpload(ChatApi(api), 'c');
        if (stop == 'start') upload.cancel();
        if (stop == 'session') await api.revokeRealtimeSession();
        await expectLater(
          upload.sendRecording(
            recording(file, ms: stop == 'duration' ? 900001 : 1000),
          ),
          fails,
        );
        expect(calls, switch (stop) {
          'presign' => 1,
          'put' => 2,
          'complete' || 'blocked' => 3,
          'conflict' => 4,
          _ => 0,
        });
        expect(await file.exists(), isFalse);
      },
    );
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
