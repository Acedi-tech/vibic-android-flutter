import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/main.dart';
import 'package:vibic_flutter_preview/theme.dart';
import 'package:vibic_flutter_preview/preview.dart' as preview;

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<void> login(
    WidgetTester t,
    String number, {
    bool wrongFirst = false,
  }) async {
    expect(find.text('Вход в Vibic'), findsOneWidget);
    expect(find.text('Демовход без отправки SMS.'), findsOneWidget);
    await t.enterText(find.byType(TextField), number);
    await t.tap(find.text('Продолжить'));
    await t.pumpAndSettle();
    expect(find.text('Тестовый код: 123456'), findsOneWidget);
    if (wrongFirst) {
      await t.enterText(find.byType(TextField), '000000');
      await t.pumpAndSettle();
      expect(find.textContaining('Неверный код'), findsOneWidget);
      expect(find.text('Анна Петрова'), findsNothing);
    }
    await t.enterText(find.byType(TextField), '123456');
    await t.pumpAndSettle();
    expect(find.text('Вход в Vibic'), findsNothing);
    expect(find.text('Анна Петрова'), findsOneWidget);
  }

  Future<void> open(WidgetTester t, {bool wrongFirst = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(402, 874);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(const VibicApp.preview(preview.LocalPreview()));
    await t.pumpAndSettle();
    await login(t, '9005550101', wrongFirst: wrongFirst);
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets(
    'demo login rejects wrong codes, logs out and resets local account',
    (t) async {
      await open(t, wrongFirst: true);
      await tap(t, find.text('Профиль'));
      expect(find.text('+7 (900) 555-01-01'), findsOneWidget);
      await t.drag(find.byType(Scrollable).first, const Offset(0, -600));
      await t.pumpAndSettle();
      await tap(t, find.text('Выйти из аккаунта'));
      await tap(t, find.text('Выйти'));
      await login(t, '9005550102');
      await tap(t, find.text('Профиль'));
      expect(find.text('+7 (900) 555-01-02'), findsOneWidget);
      expect(find.text('+7 (900) 555-01-01'), findsNothing);
      expect(await const FlutterSecureStorage().readAll(), isEmpty);
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('both profile QR dialogs render within the phone width', (
    t,
  ) async {
    await open(t);
    await tap(t, find.text('Профиль'));
    await tap(t, find.byTooltip('QR-код username'));
    expect(find.text('Скопировать ссылку'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(t, find.text('Чаты'));
    await tap(t, find.text('Анна Петрова'));
    await tap(t, find.text('Анна Петрова'));
    await tap(t, find.byTooltip('QR-код профиля'));
    expect(find.text('Скопировать ссылку'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('local preview sends in memory and opens the Vibes tab', (
    t,
  ) async {
    await open(t);
    await tap(t, find.text('Анна Петрова'));
    await t.enterText(find.byType(TextField), 'До встречи!');
    await t.pump();
    await tap(t, find.byTooltip('Отправить'));
    expect(find.text('До встречи!'), findsOneWidget);
    await tap(t, find.byTooltip('Назад'));
    expect(find.text('До встречи!'), findsOneWidget);
    await tap(t, find.text('Вайбы'));
    expect(find.text('Редакция'), findsOneWidget);
    expect(find.text('Анна Петрова'), findsNothing);
    await tap(t, find.text('Чаты'));
    expect(find.text('До встречи!'), findsOneWidget);
  });

  testWidgets('preview uses the approved editable profile and theme page', (
    t,
  ) async {
    await open(t);
    await tap(t, find.text('Профиль'));
    expect(find.text('@vibic_demo'), findsOneWidget);
    expect(find.text('username'), findsOneWidget);
    await tap(t, find.byTooltip('Редактировать профиль'));
    await t.enterText(find.byType(TextFormField).at(2), '');
    await tap(t, find.text('Сохранить'));
    expect(find.text('username'), findsNothing);
    await tap(t, find.text('Тема оформления'));
    await tap(t, find.text('Светлая'));
    expect(
      Theme.of(t.element(find.text('Светлая'))).brightness,
      Brightness.light,
    );
    await tap(t, find.byTooltip('Назад'));
    await t.pumpAndSettle();
    await tap(t, find.text('Чаты'));
    expect(Theme.of(t.element(find.text('Чаты'))).brightness, Brightness.light);
    await tap(t, find.text('Профиль'));
    expect(find.text('username'), findsNothing);
  });

  testWidgets('demo group keeps selected participants and local messages', (
    t,
  ) async {
    await open(t);
    await tap(t, find.byTooltip('Новый чат'));
    await tap(t, find.text('Сообщество'));
    await tap(t, find.text('Анна Петрова'));
    await tap(t, find.widgetWithIcon(FilledButton, Icons.arrow_forward));
    final create = find.widgetWithText(FilledButton, 'Создать сообщество');
    await tap(t, create);
    expect(find.text('Введите название'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).first, 'Студия');
    await tap(t, create);
    expect(find.text('2 участника'), findsOneWidget);
    await tap(t, find.byTooltip('Назад'));
    await tap(t, find.text('Студия'));
    await t.enterText(find.byType(TextField), 'Всем привет!');
    await t.pump();
    await tap(t, find.byTooltip('Отправить'));
    await tap(t, find.byTooltip('Назад'));
    await tap(t, find.text('Студия'));
    expect(find.text('Всем привет!'), findsOneWidget);
    expect(find.text('2 участника'), findsOneWidget);
  });

  testWidgets('demo vibe rejects a taken username and opens in Vibes', (
    t,
  ) async {
    await open(t);
    await tap(t, find.byTooltip('Новый чат'));
    await tap(t, find.text('Вайб'));
    await t.enterText(find.byType(TextFormField).first, 'Путешествия');
    final username = find.byType(TextFormField).at(1);
    await t.enterText(username, 'Editorial');
    final create = find.widgetWithText(FilledButton, 'Создать вайб');
    await tap(t, create);
    expect(find.text('Это публичное имя уже занято'), findsOneWidget);
    await t.enterText(username, 'City_walks');
    await tap(t, create);
    expect(find.text('@city_walks'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Встречаемся в парке');
    await t.pump();
    await tap(t, find.byTooltip('Отправить'));
    await tap(t, find.byTooltip('Назад'));
    expect(find.text('Путешествия'), findsOneWidget);
    await tap(t, find.text('Чаты'));
    expect(find.text('Путешествия'), findsNothing);
    await tap(t, find.text('Вайбы'));
    await tap(t, find.text('Путешествия'));
    expect(find.text('Встречаемся в парке'), findsOneWidget);
  });

  testWidgets('tapping below the message baseline still focuses the input', (
    t,
  ) async {
    await open(t);
    await tap(t, find.text('Анна Петрова'));
    final field = find.byType(TextField);
    final rect = t.getRect(field);
    expect(rect.height, greaterThanOrEqualTo(44));
    await t.tapAt(rect.center + const Offset(0, 17));
    await t.pumpAndSettle();
    expect(t.testTextInput.isVisible, isTrue);
  }, variant: TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS}));

  final ios = TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS});
  final lens = find.byKey(const ValueKey('ios-glass-lens'));
  testWidgets(
    'iOS lens follows a held finger, committing only the released tab',
    (t) async {
      await open(t);
      Offset center(String name) => t.getCenter(find.text(name));
      final start = center('Чаты');
      final middle = center('Вайбы');
      final end = center('Профиль');
      expect(t.getCenter(lens).dx, closeTo(start.dx, 1));
      final finger = await t.startGesture(start);
      await t.pumpAndSettle();
      await t.pump(const Duration(milliseconds: 600));
      await finger.moveTo(middle);
      await t.pumpAndSettle();
      expect(t.getCenter(lens).dx, closeTo(middle.dx, 1));
      expect(find.text('Анна Петрова'), findsOneWidget);
      await finger.moveTo(Offset.lerp(middle, end, .4)!);
      await t.pumpAndSettle();
      expect(
        t.getCenter(lens).dx,
        closeTo(Offset.lerp(middle, end, .4)!.dx, 1),
      );
      await finger.moveTo(end);
      await t.pumpAndSettle();
      expect(find.text('Анна Петрова'), findsOneWidget);
      await finger.up();
      await t.pumpAndSettle();
      expect(find.text('@vibic_demo'), findsOneWidget);
      expect(t.getCenter(lens).dx, closeTo(end.dx, 1));

      await t.dragFrom(end, middle - end);
      await t.pumpAndSettle();
      expect(find.text('Анна Петрова'), findsNothing);
      expect(find.text('Редакция'), findsOneWidget);
      await tap(t, find.text('Чаты'));
      expect(t.getCenter(lens).dx, closeTo(start.dx, 1));
    },
    variant: ios,
  );

  testWidgets('iOS holds Profile on a diagonal exit and allows dragging back', (
    t,
  ) async {
    await open(t);
    final chats = t.getCenter(lens);
    final profile = t.getCenter(find.text('Профиль'));
    final vibes = t.getCenter(find.text('Вайбы'));
    for (final returnToBar in [true, false]) {
      final finger = await t.startGesture(chats);
      await finger.moveTo(profile);
      await t.pumpAndSettle();
      await finger.moveBy(const Offset(60, -120));
      await t.pumpAndSettle();
      expect(t.getCenter(lens).dx, closeTo(profile.dx, 1));
      expect(find.text('Анна Петрова'), findsOneWidget);
      if (returnToBar) {
        await finger.moveTo(vibes);
        await t.pumpAndSettle();
        expect(t.getCenter(lens).dx, closeTo(vibes.dx, 1));
        await finger.cancel();
      } else {
        await finger.up();
      }
      await t.pumpAndSettle();
      expect(
        t.getCenter(lens).dx,
        closeTo(returnToBar ? chats.dx : profile.dx, 1),
      );
    }
    expect(find.text('@vibic_demo'), findsOneWidget);
  }, variant: ios);

  testWidgets('iOS handles fast sweeps past either end of the glass bar', (
    t,
  ) async {
    await open(t);
    for (final direction in [1, -1]) {
      final finger = await t.startGesture(t.getCenter(lens));
      await finger.moveTo(t.getCenter(find.text('Вайбы')));
      await finger.moveBy(Offset(155.0 * direction, -100));
      await finger.up();
      await t.pumpAndSettle();
      expect(
        find.text(direction == 1 ? '@vibic_demo' : 'Анна Петрова'),
        findsOneWidget,
      );
    }
  }, variant: ios);

  for (final reduced in [false, true]) {
    testWidgets(
      'iOS animates just the icon under the lens, reduce motion = $reduced',
      (t) async {
        t.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduced);
        addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
        await open(t);
        final icon = find.byWidgetPredicate(
          (w) => w is AssetIcon && w.name == 'megaphone',
        );
        final label = find.text('Вайбы');
        final origin = t.getCenter(icon);
        final target = t.getCenter(label);
        final finger = await t.startGesture(t.getCenter(lens));
        await finger.moveTo(target);
        await t.pump();
        await t.pump(const Duration(milliseconds: 110));
        expect(
          t.getCenter(icon).dy,
          reduced ? equals(origin.dy) : lessThan(origin.dy - 1),
        );
        expect(t.getCenter(label), target);
        await finger.up();
        await t.pumpAndSettle();
        expect(t.getCenter(icon), origin);
      },
      variant: ios,
    );
  }

  for (final cancel in [true, false]) {
    testWidgets(
      'iOS lens returns after ${cancel ? "system cancellation" : "leaving the bar"}',
      (t) async {
        await open(t);
        final start = t.getCenter(lens);
        final finger = await t.startGesture(start);
        await finger.moveBy(const Offset(90, 0));
        await t.pumpAndSettle();
        if (cancel) {
          await finger.cancel();
        } else {
          await finger.moveBy(const Offset(0, -120));
          await finger.up();
        }
        await t.pumpAndSettle();
        expect(find.text('Анна Петрова'), findsOneWidget);
        expect(t.getCenter(lens).dx, closeTo(start.dx, 1));
      },
      variant: ios,
    );
  }
}
