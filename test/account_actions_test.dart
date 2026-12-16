import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:vibic_flutter_preview/account_ui.dart';
import 'package:vibic_flutter_preview/voice_autoplay.dart';
import 'package:vibic_flutter_preview/theme.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/account_api.dart';
import 'package:vibic_flutter_preview/main.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

final _server = Uri.parse('https://actions.invalid/v2');
final _key = 'vibic.refresh.$_server';
const _storage = FlutterSecureStorage();
http.Response _json(Object value, [int status = 200]) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json'},
);
VibicApi _client(
  http.Response Function(http.Request) handle, {
  VibicJson? profile,
  bool sessionsFixture = true,
}) => VibicApi(
  baseUrl: _server,
  socketConnector: null,
  client: MockClient((request) async {
    switch ('${request.method} ${request.url.path}') {
      case 'POST /v2/auth/refresh':
        return _json({
          'access_token': 'test',
          'refresh_token': 'new',
          'access_expires_at': '2099-01-01T00:00:00Z',
        });
      case 'GET /v2/me':
        return _json(
          profile ??
              {
                'id': 'me',
                'first_name': 'Анна',
                'phone': '+70000000000',
                'username': 'anna_demo',
              },
        );
      case 'GET /v2/me/sessions' when sessionsFixture:
        return _json({
          'items': [
            {
              'id': 'me',
              'device_name': 'Test',
              'platform': 'android',
              'is_current': true,
            },
          ],
        });
      case 'GET /v2/chats':
        return _json({'items': [], 'next_cursor': null});
      default:
        return handle(request);
    }
  }),
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const contacts = MethodChannel('flutter_contacts');
  setUp(
    () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
      contacts,
      (_) async => 'notDetermined',
    ),
  );
  tearDown(
    () =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(contacts, null),
  );
  setUp(() => FlutterSecureStorage.setMockInitialValues({_key: 'old'}));
  final fails = throwsA(isA<VibicProblem>());
  test('preferences require complete data and server confirmation of a single field', () async {
    const settings = {
      'last_seen': 'nobody',
      'phone': 'contacts',
      'push_enabled': true,
      'show_preview': true,
      'findable_by_phone': true,
    };
    var calls = 0;
    final api = _client((r) {
      expect(r.url.path, '/v2/me/settings');
      calls++;
      if (r.method == 'GET') return _json({...settings}..remove('phone'));
      expect(jsonDecode(r.body), {'phone': 'nobody'});
      return _json(settings);
    });
    await api.restoreSession();
    await expectLater(api.accountSettings(), fails);
    await expectLater(
      api.accountSettings(field: 'phone', value: 'nobody'),
      fails,
    );
    await expectLater(
      api.accountSettings(field: 'phone', value: 'unsupported'),
      fails,
    );
    expect(calls, 2);
  });
  test('block list uses the opaque cursor, rejects repeated pages and malformed previews', () async {
    var page = 0;
    final api = _client((r) {
      expect(r.url.path, '/v2/me/blocks');
      final cursor = r.url.queryParameters['cursor'];
      final index = page++;
      expect(cursor, index == 1 || index == 3 ? 'a+b/c==' : null);
      return _json({
        'items': [
          {
            'user': {
              'id': 'id$index',
              'first_name': 'Имя',
              if (index == 4) 'username': 42,
            },
          },
        ],
        'next_cursor': index == 1 || index == 4 ? null : 'a+b/c==',
      });
    });
    await api.restoreSession();
    expect(await api.accountCollection(blocked: true), hasLength(2));
    await expectLater(api.accountCollection(blocked: true), fails);
    await expectLater(api.accountCollection(blocked: true), fails);
    expect(page, 5);
  });
  test('never offers session controls with ambiguous device identity or partial data', () async {
    const me = {
      'id': 'me',
      'platform': 'android',
      'device_name': 'Pixel',
      'is_current': true,
    };
    final other = {...me, 'id': 'other', 'is_current': false};
    final responses = [
      {
        'items': [other],
      },
      {
        'items': [
          me,
          {...me, 'id': 'other'},
        ],
      },
      {
        'items': [
          me,
          {...other, 'id': 'me'},
        ],
      },
      {
        'items': [
          me,
          {...other, 'id': '..'},
        ],
      },
      {
        'items': [me],
        'next_cursor': 'unavailable',
      },
    ];
    final api = _client((r) {
      expect(r.method, 'GET');
      expect(r.url.path, '/v2/me/sessions');
      return _json(responses.removeAt(0));
    }, sessionsFixture: false);
    await api.restoreSession();
    while (responses.isNotEmpty) {
      await expectLater(api.accountCollection(blocked: false), fails);
    }
  });
  test(
    'account removal requires a six-digit code and a confirmed 204',
    () async {
      final responses = [
        _json({'code': 'invalid_code'}, 422),
        _json({}, 202),
        _json({'code': 'forbidden'}, 403),
        http.Response('', 204),
      ];
      final api = _client((r) {
        expect(r.method, 'POST');
        expect(r.url.path, '/v2/me/deletion');
        expect(jsonDecode(r.body), {'code': '012345'});
        return responses.removeAt(0);
      });
      await api.restoreSession();
      await expectLater(api.deleteAccount('1234'), fails);
      for (var i = 0; i < 3; i++) {
        await expectLater(api.deleteAccount('012345'), fails);
        expect(api.activeSession, isNotNull);
        expect(await _storage.read(key: _key), 'new');
      }
      await api.deleteAccount('012345');
      expect(api.sessionExpired.value, isTrue);
      expect(api.activeSession, isNull);
      expect(await _storage.read(key: _key), isNull);
    },
  );
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t, VibicApi api) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(VibicApp(api: api));
    await t.pumpAndSettle();
    await tap(t, find.text('Профиль'));
  }

  testWidgets(
    'voice autoplay defaults on and can be turned off across restarts',
    (t) async {
      VibicApi client() =>
          _client((_) => throw StateError('unexpected request'));
      await open(t, client());
      expect(await VoiceAutoplay.read(), isTrue);
      await tap(t, find.text('Автопереход'));
      expect(await VoiceAutoplay.read(), isFalse);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await open(t, client());
      expect(await VoiceAutoplay.read(), isFalse);
      await tap(t, find.text('Автопереход'));
      expect(await VoiceAutoplay.read(), isTrue);
    },
  );

  testWidgets(
    'theme page stays open, moves the check and persists the latest selection across restart',
    (t) async {
      VibicApi client() =>
          _client((_) => throw StateError('unexpected request'));
      await open(t, client());
      await tap(t, find.text('Тема оформления'));
      expect(find.text('Выберите тему оформления'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      final check = find.byWidgetPredicate(
        (w) => w is AssetIcon && w.name == 'account-check',
      );
      void selected(String label, Brightness value) {
        expect(check, findsOneWidget);
        expect(
          t.getCenter(check).dy,
          closeTo(t.getCenter(find.text(label)).dy, 1),
        );
        expect(Theme.of(t.element(find.text(label))).brightness, value);
      }

      selected('Тёмная', Brightness.dark);
      addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
      t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      await tap(t, find.text('Как в системе'));
      selected('Как в системе', Brightness.light);
      t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await t.pumpAndSettle();
      selected('Как в системе', Brightness.dark);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump();
      await open(t, client());
      expect(find.text('Как в системе'), findsOneWidget);
      await tap(t, find.text('Тема оформления'));
      selected('Как в системе', Brightness.dark);
      await tap(t, find.text('Светлая'));
      selected('Светлая', Brightness.light);
      await tap(t, find.text('Тёмная'));
      selected('Тёмная', Brightness.dark);
      await tap(t, find.text('Светлая'));
      await tap(t, find.byTooltip('Назад'));
      expect(find.text('Светлая'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump();
      await open(t, client());
      expect(find.text('Светлая'), findsOneWidget);
      expect(
        Theme.of(t.element(find.text('Анна'))).brightness,
        Brightness.light,
      );
      await t.pump(const Duration(seconds: 6));
    },
  );

  testWidgets(
    'adding and clearing both optional fields through the editor updates the profile',
    (t) async {
      final user = <String, dynamic>{
        'id': 'me',
        'first_name': 'Анна',
        'phone': '+70000000000',
      };
      final requests = <Object>[];
      final api = _client((r) {
        expect(r.url.path, '/v2/me');
        expect(r.method, 'PATCH');
        final fields = jsonDecode(r.body) as VibicJson;
        requests.add(fields);
        user.addAll(fields);
        return _json(user);
      }, profile: user);
      await open(t, api);
      Future<void> edit(String username, String bio) async {
        await tap(t, find.byTooltip('Редактировать профиль'));
        final fields = find.byType(TextFormField);
        expect(fields, findsNWidgets(4));
        await t.enterText(fields.at(2), username);
        await t.enterText(fields.at(3), bio);
        await tap(t, find.text('Сохранить'));
      }

      expect(find.text('username'), findsNothing);
      await edit('anna_demo', 'Всегда на связи');
      expect(find.text('@anna_demo'), findsOneWidget);
      expect(find.text('Всегда на связи'), findsOneWidget);
      await edit('', '');
      expect(find.text('username'), findsNothing);
      expect(find.text('О себе'), findsNothing);
      expect(find.byTooltip('QR-код профиля'), findsNothing);
      expect(requests, [
        {'username': 'anna_demo', 'bio': 'Всегда на связи'},
        {'username': null, 'bio': null},
      ]);
      await t.pump(const Duration(seconds: 6));
    },
  );

  for (final brightness in Brightness.values) {
    for (final hasName in [false, true]) {
      for (final hasBio in [false, true]) {
        testWidgets(
          'profile ${brightness.name} username=$hasName bio=$hasBio',
          (t) async {
            await _storage.write(
              key: 'vibic.appearance',
              value: brightness.name,
            );
            final user = {
              'id': 'me',
              'first_name': 'Анна',
              'phone': '+70000000000',
              'username': hasName
                  ? 'anna_demo'
                  : hasBio
                  ? null
                  : '  ',
              'bio': hasBio
                  ? 'Всегда на связи'
                  : hasName
                  ? ''
                  : null,
            };
            await open(
              t,
              _client(
                (_) => throw StateError('unexpected request'),
                profile: user,
              ),
            );
            expect(find.text('Анна'), findsOneWidget);
            expect(
              find.text('username'),
              hasName ? findsOneWidget : findsNothing,
            );
            expect(
              find.text('@anna_demo'),
              hasName ? findsOneWidget : findsNothing,
            );
            expect(
              find.byTooltip('QR-код профиля'),
              hasName ? findsOneWidget : findsNothing,
            );
            expect(
              find.byTooltip('QR-код username'),
              hasName ? findsOneWidget : findsNothing,
            );
            expect(find.text('О себе'), hasBio ? findsOneWidget : findsNothing);
            expect(
              find.text('Всегда на связи'),
              hasBio ? findsOneWidget : findsNothing,
            );
            expect(find.text('Имя пользователя'), findsNothing);
            expect(find.text('Указать имя пользователя'), findsNothing);
            expect(find.text('Добавить описание'), findsNothing);
            expect(find.byTooltip('Редактировать профиль'), findsOneWidget);
            final phone = t.getBottomLeft(find.text('+7 (000) 000-00-00')).dy;
            final header = t.getTopLeft(find.text('АККАУНТ')).dy;
            expect(
              header - phone,
              closeTo(
                8 +
                    (hasName ? 49 : 0) +
                    (hasBio ? 49 : 0) +
                    (hasName && hasBio ? 4 : 0) +
                    (hasName || hasBio ? 7 : 0),
                3,
              ),
            );
            await t.pump(const Duration(seconds: 6));
          },
        );
      }
    }
    testWidgets(
      'profile scrolls behind the floating bar in ${brightness.name} mode',
      (t) async {
        await _storage.write(key: 'vibic.appearance', value: brightness.name);
        final bottom = brightness == Brightness.light ? 24.0 : 44.0;
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 720);
        t.view.padding = FakeViewPadding(bottom: bottom);
        t.view.viewPadding = FakeViewPadding(bottom: bottom);
        addTearDown(t.view.resetPadding);
        addTearDown(t.view.resetViewPadding);
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetPhysicalSize);
        final capture = GlobalKey();
        await t.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: VibicApp(
              api: _client((_) => throw StateError('unexpected request')),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.pump(const Duration(seconds: 5));
        await tap(t, find.text('Профиль'));
        final nav = find.ancestor(
          of: find.text('Профиль'),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.constraints?.maxWidth == 260,
          ),
        );
        final bar = t.getRect(nav);
        expect(bar.bottom, closeTo(720 - bottom - 4, 1));
        final scrollable = t
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        scrollable.jumpTo(scrollable.maxScrollExtent);
        await t.pumpAndSettle();
        final panel = find.ancestor(
          of: find.text('Выйти из аккаунта'),
          matching: find.byType(AccountPanel),
        );
        scrollable.jumpTo(
          scrollable.pixels + t.getCenter(panel).dy - bar.center.dy,
        );
        await t.pumpAndSettle();
        final target = t.getRect(panel);
        expect(target.center.dy, closeTo(bar.center.dy, 1));
        final color = VibicPalette.of(t.element(panel))[VibicColor.chatMenu];
        final pixels = await t.runAsync(() async {
          final boundary =
              capture.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await boundary.toImage();
          try {
            final data = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            return data!.buffer.asUint8List();
          } finally {
            image.dispose();
          }
        });
        for (final x in [26, 364]) {
          final i = (bar.center.dy.floor() * 390 + x) * 4;
          final rgba = pixels!.sublist(i, i + 4);
          expect(
            ui.Color.fromARGB(rgba[3], rgba[0], rgba[1], rgba[2]).toARGB32(),
            color.toARGB32(),
            reason:
                'The profile card must be visible beside the navigation bar at x=$x',
          );
        }
        scrollable.jumpTo(scrollable.maxScrollExtent);
        await t.pumpAndSettle();
        expect(t.getRect(panel).bottom, lessThan(bar.top));
        await tap(t, find.text('Выйти из аккаунта'));
        expect(find.text('Выйти из аккаунта?'), findsOneWidget);
        await tap(t, find.text('Отмена'));
        await tap(t, find.text('Чаты'));
        expect(find.byTooltip('Новый чат'), findsOneWidget);
      },
    );

    testWidgets(
      'server help has working answers and omits local ratings in ${brightness.name} mode',
      (t) async {
        await _storage.write(key: 'vibic.appearance', value: brightness.name);
        await open(t, _client((r) => throw StateError('Unexpected request')));
        final help = find.text('Помощь');
        expect(Theme.of(t.element(help)).brightness, brightness);
        expect(find.text('Оценить Vibic'), findsNothing);
        await tap(t, help);
        expect(find.byType(BottomSheet), findsNothing);
        await tap(t, find.text('Как найти человека?'));
        expect(find.textContaining('введите имя пользователя'), findsOneWidget);
        expect(find.textContaining('123456'), findsNothing);
        expect(find.text('Раздел готовится'), findsNothing);
        await tap(t, find.byTooltip('Назад'));
        expect(find.byTooltip('Редактировать профиль'), findsOneWidget);
      },
    );
  }
  testWidgets(
    'cancel before SMS, back after SMS and explicit removal with one request',
    (t) async {
      var sms = 0;
      var deletions = 0;
      final api = _client((r) {
        expect(r.method, 'POST');
        if (r.url.path == '/v2/me/deletion/send-code') {
          sms++;
          return _json({'code_length': 6, 'retry_after': 60}, 202);
        }
        expect(r.url.path, '/v2/me/deletion');
        expect(jsonDecode(r.body), {'code': '000001'});
        deletions++;
        return http.Response('', 204);
      });
      await open(t, api);
      await tap(t, find.byTooltip('Редактировать профиль'));
      await tap(t, find.text('Удалить аккаунт'));
      expect(
        find.textContaining('без администраторов будут удалены'),
        findsOneWidget,
      );
      await tap(t, find.text('Отмена'));
      expect(sms, 0);
      Future<void> requestCode() async {
        await tap(t, find.text('Удалить аккаунт'));
        await tap(t, find.text('Отправить SMS'));
        expect(find.text('Код из SMS'), findsOneWidget);
      }

      await requestCode();
      await tap(t, find.byTooltip('Назад'));
      expect(sms, 1);
      expect(deletions, 0);
      await requestCode();
      await t.enterText(find.byType(TextField), '000001');
      await t.pump();
      await tap(t, find.widgetWithText(FilledButton, 'Удалить аккаунт'));
      expect(deletions, 1);
      expect(api.sessionExpired.value, isTrue);
      expect(await _storage.read(key: _key), isNull);
      expect(find.text('Код из SMS'), findsNothing);
      expect(find.text('Профиль'), findsNothing);
    },
  );
}
