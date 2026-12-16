import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vibic_flutter_preview/main.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

Future<void> main() async {
  if (!kDebugMode ||
      !Platform.isIOS ||
      !const bool.fromEnvironment("VIBIC_SIMULATOR_TEST"))
    throw UnsupportedError("Debug simulator only");
  WidgetsFlutterBinding.ensureInitialized();
  final uri = Uri.parse('https://local-test.invalid/v2');
  FlutterSecureStorage.setMockInitialValues({'vibic.refresh.$uri': 'fake'});
  Map<String, Object> message(int i) => {
    'id': 'm$i',
    'chat_id': 'demo',
    'seq': i,
    'event_seq': i,
    'content': i == 3 ? 'Alpine lake 2026' : 'Message $i',
    'type': 'text',
    'is_mine': false,
  };
  final api = VibicApi(
    baseUrl: uri,
    socketConnector: null,
    client: MockClient((r) async {
      http.Response json(Object body) => http.Response.bytes(
        utf8.encode(jsonEncode(body)),
        200,
        headers: {'content-type': 'application/json'},
      );
      switch (r.url.path) {
        case '/v2/auth/refresh':
          return json({
            'access_token': 'mock',
            'refresh_token': 'mock',
            'access_expires_at': '2099-01-01T00:00:00Z',
          });
        case '/v2/me':
          return json({'id': 'qa', 'first_name': 'QA'});
        case '/v2/chats':
          return json({
            'items': [
              {
                'id': 'demo',
                'name': 'Alpine Club',
                'type': 'group',
                'last_read_seq': 90,
                'last_event_seq': 90,
                'unread_count': 0,
              },
            ],
            'next_cursor': null,
          });
        case '/v2/chats/demo/messages':
          final q = r.url.queryParameters;
          final end = (int.tryParse(q['before_seq'] ?? '') ?? 91) - 1;
          final start = q.containsKey('around_seq')
              ? 1
              : (end - 29).clamp(1, 90);
          return json({
            'items': [for (var i = start; i <= end; i++) message(i)],
            'has_more_before': start > 1,
          });
        case '/v2/chats/demo/changes':
          return json({'items': [], 'has_more': false});
        default:
          return http.Response('{}', 404);
      }
    }),
  );
  runApp(VibicApp(api: api));
}
