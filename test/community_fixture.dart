import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

http.Response json(Object data, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  status,
  headers: {'content-type': 'application/json'},
);
VibicApi makeApi(
  MockClientHandler handler, {
  List<Map<String, Object?>> chats = const [],
}) {
  final uri = Uri.parse('https://vibes.invalid/v2');
  FlutterSecureStorage.setMockInitialValues({'vibic.refresh.$uri': 'old'});
  return VibicApi(
    baseUrl: uri,
    socketConnector: null,
    client: MockClient((r) async {
      switch (r.url.path) {
        case '/v2/auth/refresh':
          return json({
            'access_token': 'access',
            'refresh_token': 'refresh',
            'access_expires_at': '2099-01-01T00:00:00Z',
          });
        case '/v2/me':
          return json({'id': 'me', 'first_name': 'Имя'});
        case '/v2/chats':
          return json({'items': chats, 'next_cursor': null});
      }
      return handler(r);
    }),
  );
}
