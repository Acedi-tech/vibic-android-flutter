import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/main.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

void main() {
  for (final probe in ['unavailable', 'error', 'delayed']) {
    testWidgets('Android GMS $probe does not block chat or resume', (
      tester,
    ) async {
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      const channel = MethodChannel('vibic/push');
      final reply = Completer<bool>();
      var checks = 0;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        expect(call.method, 'hasGoogleServices');
        checks++;
        if (probe == 'error') throw PlatformException(code: 'unavailable');
        if (probe == 'delayed') return reply.future;
        return false;
      });
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      final base = Uri.parse('https://vibic.invalid/v2');
      FlutterSecureStorage.setMockInitialValues({
        'vibic.refresh.$base': 'mock',
      });
      final unexpected = <String>[];
      http.Response json(Object data) => http.Response.bytes(
        utf8.encode(jsonEncode(data)),
        200,
        headers: {'content-type': 'application/json'},
      );
      final api = VibicApi(
        baseUrl: base,
        socketConnector: null,
        client: MockClient((request) async {
          switch ('${request.method} ${request.url.path}') {
            case 'POST /v2/auth/refresh':
              return json({
                'access_token': 'mock',
                'refresh_token': 'mock',
                'access_expires_at': '2099-01-01T00:00:00Z',
              });
            case 'GET /v2/me':
              return json({'id': 'me', 'first_name': 'Анна'});
            case 'GET /v2/chats':
              return json({
                'items': [
                  if (!request.url.queryParameters.containsKey('type'))
                    {
                      'id': 'one',
                      'type': 'private',
                      'block': 'none',
                      'peer': {'id': 'other', 'first_name': 'Борис'},
                      'last_event_seq': 1,
                      'created_at': '2026-12-11T10:00:00Z',
                    },
                ],
              });
            case 'GET /v2/chats/one/messages':
              return json({
                'items': [
                  {
                    'id': 'first',
                    'chat_id': 'one',
                    'seq': 1,
                    'event_seq': 1,
                    'type': 'text',
                    'content': 'История без GMS',
                    'is_mine': false,
                    'created_at': '2026-12-11T10:00:00Z',
                  },
                ],
              });
            case 'GET /v2/chats/one/changes':
              return json({'items': [], 'has_more': false});
            default:
              unexpected.add(request.url.path);
              return json({});
          }
        }),
      );
      await tester.pumpWidget(VibicApp(api: api));
      await tester.pumpAndSettle();
      expect(checks, 1);
      await tester.tap(find.text('Борис'));
      await tester.pumpAndSettle();
      expect(find.text('История без GMS'), findsOneWidget);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 15));
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('История без GMS'), findsOneWidget);
      // Let the unrelated contacts permission probe time out after resume.
      await tester.pump(const Duration(seconds: 6));
      reply.complete(false);
      await tester.pumpAndSettle();
      expect(unexpected, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
