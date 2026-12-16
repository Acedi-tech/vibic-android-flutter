part of 'vibic_api.dart';

bool validResourceId(String id) =>
    id.isNotEmpty &&
    id != '.' &&
    id != '..' &&
    !RegExp(r'[\s/\\?#%\x00-\x1f\x7f]').hasMatch(id);

Uri? mediaEndpoint(Object? raw, {bool testStand = false}) {
  if (raw is! String || RegExp(r'[\s\\]').hasMatch(raw)) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.host.isEmpty ||
      (uri.scheme != 'https' &&
          !(testStand &&
              uri.scheme == 'http' &&
              uri.path.startsWith('/v2/media/') &&
              uri.origin == Uri.parse(internalV2Url).origin)) ||
      uri.hasFragment ||
      uri.userInfo.isNotEmpty ||
      uri.port < 1 ||
      uri.port > 65535)
    return null;
  return uri;
}

enum MediaKind {
  image('image', 10),
  video('video', 200),
  videoNote('video_note', 20),
  voice('voice', 20),
  document('document', 100),
  avatar('avatar', 5),
  thumbnail('thumbnail', 1);

  const MediaKind(this.wire, this.mebibytes);
  final String wire;
  final int mebibytes;
}

class MediaMetadata {
  const MediaMetadata(
    this.kind, {
    this.fileName,
    this.width,
    this.height,
    this.durationMs,
    this.waveform,
    this.thumbnailId,
  });
  final MediaKind kind;
  final String? fileName;
  final int? width, height, durationMs;
  final List<int>? waveform;
  final String? thumbnailId;

  VibicJson request(int size) {
    const invalid = VibicProblem('Проверьте параметры вложения.');
    if (size < 1 || size > kind.mebibytes * 1024 * 1024)
      throw const VibicProblem('Недопустимый размер файла.');
    final name = fileName;
    if (name == null && kind == MediaKind.document) throw invalid;
    if (name != null &&
        (name.trim().isEmpty ||
            name.runes.length > 255 ||
            name == '.' ||
            name == '..' ||
            RegExp(r'[/\\\x00-\x1f\x7f]').hasMatch(name)))
      throw invalid;
    final w = width,
        h = height,
        ms = durationMs,
        levels = waveform,
        thumb = thumbnailId;
    if ((w == null) != (h == null) ||
        (w != null && w < 1) ||
        (h != null && h < 1) ||
        (ms != null && ms < 0))
      throw invalid;
    if (kind == MediaKind.videoNote &&
        (ms == null || ms < 1 || ms > 60000 || w == null || w != h || w > 640))
      throw invalid;
    if (kind == MediaKind.voice && (ms == null || ms < 1 || ms > 900000))
      throw invalid;
    if (levels != null &&
        (kind != MediaKind.voice ||
            levels.length > 100 ||
            levels.any((x) => x < 0 || x > 255)))
      throw invalid;
    if (thumb != null &&
        (!validResourceId(thumb) ||
            !{MediaKind.video, MediaKind.videoNote}.contains(kind)))
      throw invalid;
    return {
      'kind': kind.wire,
      'size': size,
      if (name != null) 'file_name': name,
      if (w != null) 'width': w,
      if (h != null) 'height': h,
      if (ms != null) 'duration_ms': ms,
      if (levels != null) 'waveform': List<int>.of(levels),
      if (thumb != null) 'thumbnail_media_id': thumb,
    };
  }
}

/// Stream the original file with backpressure. Another PUT opens a new stream.
class _StoragePut extends http.BaseRequest with http.Abortable {
  _StoragePut(Uri uri, this._open, int bytes, this.abortTrigger)
    : super('PUT', uri) {
    followRedirects = false;
    contentLength = bytes;
  }
  final Stream<List<int>> Function() _open;
  @override
  final Future<void> abortTrigger;
  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_open());
  }
}

/// One recording or selection. A revoked permission must also stop a retry
/// scheduled after a token refresh or an incomplete storage upload.
class UploadCancellation {
  final _cancelled = ValueNotifier(false);
  void cancel() => _cancelled.value = true;
  void check() {
    if (_cancelled.value) {
      throw const VibicProblem('Отправка отменена.', code: 'upload_cancelled');
    }
  }
}

extension MediaUploads on VibicApi {
  Future<String> uploadFile(
    File file,
    MediaMetadata metadata, {
    UploadCancellation? cancellation,
  }) async {
    cancellation?.check();
    final generation = _sessionGeneration;
    _checkSession(generation);
    try {
      final size = await file.length();
      return await _uploadMedia(
        metadata,
        size,
        () => file.openRead(),
        generation,
        cancellation: cancellation,
      );
    } on FileSystemException {
      throw const VibicProblem('Не удалось прочитать файл.');
    }
  }

  Future<String> _uploadMedia(
    MediaMetadata metadata,
    int size,
    Stream<List<int>> Function() open,
    int generation, {
    UploadCancellation? cancellation,
  }) async {
    _checkSession(generation);
    final upload = await authorized(
      'POST',
      '/media/uploads',
      cancellation: cancellation,
      body: metadata.request(size),
    );
    const invalid = VibicProblem('Сервер вернул неверные параметры загрузки.');
    final id = upload['media_id'], dest = upload['upload'];
    if (id is! String || !validResourceId(id) || dest is! VibicJson)
      throw invalid;
    final url = mediaEndpoint(dest['url'], testStand: testStand);
    final raw = dest['expires_at'];
    final expires = raw is String ? DateTime.tryParse(raw) : null;
    final requiredHeaders = dest['headers'];
    if (url == null ||
        expires == null ||
        dest['method'] != 'PUT' ||
        requiredHeaders is! VibicJson)
      throw invalid;
    final headers = <String, String>{};
    for (final entry in requiredHeaders.entries) {
      final key = entry.key.toLowerCase(), value = entry.value;
      if (value is! String ||
          RegExp(r'[\r\n\x00]').hasMatch(value) ||
          !RegExp(r'^[a-z0-9_-]+$').hasMatch(key) ||
          headers.containsKey(key) ||
          const {
            'authorization',
            'proxy-authorization',
            'cookie',
            'host',
            'transfer-encoding',
            'connection',
          }.contains(key) ||
          (key == 'content-length' && value != size.toString()))
        throw invalid;
      headers[key] = value;
    }
    for (var attempt = 0; ; attempt++) {
      _checkSession(generation);
      if (!expires.isAfter(DateTime.now()))
        throw const VibicProblem('Срок загрузки истёк. Выберите файл ещё раз.');
      cancellation?.check();
      await _putFile(url, headers, size, open, generation, cancellation);
      cancellation?.check();
      _checkSession(generation);
      try {
        final result = await authorized(
          'POST',
          '/media/' + Uri.encodeComponent(id) + '/complete',
          expectedStatuses: const {200},
          cancellation: cancellation,
        );
        cancellation?.check();
        if (result['blocked'] == true)
          throw const VibicProblem('Файл заблокирован', code: 'media_blocked');
        if (result['id'] != id ||
            result['kind'] != metadata.kind.wire ||
            result['file_size'] != size ||
            result['blocked'] != false)
          throw invalid;
        return id;
      } on VibicProblem catch (e) {
        if (attempt != 0 || e.status != 409 || e.code != 'upload_incomplete')
          rethrow;
      }
    }
  }

  Future<void> _putFile(
    Uri url,
    Map<String, String> headers,
    int size,
    Stream<List<int>> Function() open,
    int generation,
    UploadCancellation? cancellation,
  ) async {
    final abort = Completer<void>();
    void cancel() {
      if (!abort.isCompleted) abort.complete();
    }

    final request = _StoragePut(url, open, size, abort.future)
      ..headers.addAll(headers);
    // Never send the API's bearer header to the signed destination.
    sessionExpired.addListener(cancel);
    cancellation?._cancelled.addListener(cancel);
    try {
      final status = await _client
          .send(request)
          .then((response) async {
            await response.stream.drain<void>();
            return response.statusCode;
          })
          .timeout(Duration(seconds: 30 + size ~/ (256 * 1024)));
      _checkSession(generation);
      if (status < 200 || status >= 300)
        throw const VibicProblem('Хранилище не приняло файл.');
    } on TimeoutException {
      cancel();
      throw const VibicProblem(
        'Загрузка заняла слишком много времени.',
        connectionFailed: true,
      );
    } on http.ClientException {
      cancellation?.check();
      _checkSession(generation);
      throw const VibicProblem(
        'Не удалось загрузить файл.',
        connectionFailed: true,
      );
    } finally {
      cancellation?._cancelled.removeListener(cancel);
      sessionExpired.removeListener(cancel);
    }
  }
}

extension PhotoDownloads on VibicApi {
  /// HTTPS or the selected internal media endpoint. No credentials or redirects.
  Future<Uint8List> downloadPhoto(Uri link, Future<void> cancelled) async {
    const invalid = VibicProblem('Не удалось загрузить фото.');
    if (mediaEndpoint(link.toString(), testStand: testStand) == null)
      throw invalid;
    final generation = sessionGeneration;
    _checkSession(generation);
    final abort = Completer<void>();
    void stop() {
      if (!abort.isCompleted) abort.complete();
    }

    sessionExpired.addListener(stop);
    unawaited(cancelled.then((_) => stop()));
    void check() {
      _checkSession(generation);
      if (abort.isCompleted) throw invalid;
    }

    Future<Uint8List> fetch() async {
      final request = http.AbortableRequest(
        'GET',
        link,
        abortTrigger: abort.future,
      )..followRedirects = false;
      final response = await _client.send(request);
      final length = response.contentLength;
      if (response.statusCode != 200 ||
          (length != null && length > PhotoCache.maxPhoto)) {
        stop();
        await response.stream.listen(null, onError: (Object _) {}).cancel();
        throw invalid;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        check();
        if (bytes.length + chunk.length > PhotoCache.maxPhoto) {
          stop();
          throw invalid;
        }
        bytes.add(chunk);
      }
      check();
      if (bytes.isEmpty) throw invalid;
      return bytes.takeBytes();
    }

    try {
      return await fetch().timeout(const Duration(seconds: 45));
    } on TimeoutException {
      stop();
      throw invalid;
    } on http.ClientException {
      throw invalid;
    } on IOException {
      throw invalid;
    } finally {
      sessionExpired.removeListener(stop);
    }
  }
}
