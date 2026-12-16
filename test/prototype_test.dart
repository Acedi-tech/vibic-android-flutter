import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/chat_recording.dart';
import 'package:vibic_flutter_preview/main.dart';
import 'package:vibic_flutter_preview/preview.dart' as preview;

void main() {
  final ios = TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS});
  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(402, 874);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(const VibicApp.preview(preview.LocalPreview()));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '9005550101');
    await tap(t, find.text('Продолжить'));
    await t.enterText(find.byType(TextField), '123456');
    await t.pumpAndSettle();
  }

  Widget overlay({bool reduced = false, double progress = 0}) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(
        viewPadding: const EdgeInsets.only(top: 58),
        disableAnimations: reduced,
      ),
      child: VideoNoteEntrance(
        bottom: 140,
        progress: progress,
        preview: const SizedBox.expand(),
      ),
    ),
  );
  Rect circle(WidgetTester t) {
    final box = t.renderObject<RenderBox>(
      find.byKey(const ValueKey('recording-circle')),
    );
    return Rect.fromPoints(
      box.localToGlobal(Offset.zero),
      box.localToGlobal(box.size.bottomRight(Offset.zero)),
    );
  }

  testWidgets(
    'video note descends from cutout, expands and stays put through timer updates',
    (t) async {
      await t.binding.setSurfaceSize(const Size(402, 874));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(overlay());
      await t.pump(const Duration(milliseconds: 200));
      final start = circle(t);
      expect(start.center.dx, closeTo(201, .1));
      expect(start.center.dy, lessThan(58));
      expect(start.width, lessThan(26));
      await t.pumpWidget(overlay(progress: .005));
      await t.pump(const Duration(milliseconds: 250));
      final middle = circle(t);
      expect(middle.center.dy, inExclusiveRange(90, 396));
      expect(middle.width, inExclusiveRange(45, 360));
      await t.pump(const Duration(milliseconds: 350));
      final end = circle(t);
      expect(end.center, const Offset(201, 396));
      expect(end.width, 370);
      await t.pumpWidget(overlay(progress: .02));
      expect(circle(t), end);
    },
  );
  testWidgets('reduced motion opens camera at its destination immediately', (
    t,
  ) async {
    await t.pumpWidget(overlay(reduced: true));
    final start = circle(t);
    expect(start.width, greaterThan(250));
    await t.pump(const Duration(milliseconds: 500));
    expect(circle(t), start);
  });
  testWidgets('channel posts are read only and mute survives reopening', (
    t,
  ) async {
    await open(t);
    await tap(t, find.text('Вайбы'));
    await tap(t, find.text('Общие вайбы'));
    await tap(t, find.text('Дизайн каждый день'));
    expect(find.text('Буквы на фасадах'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tap(t, find.text('Выключить уведомления'));
    await tap(t, find.byTooltip('Назад'));
    await tap(t, find.text('Дизайн каждый день'));
    await tap(t, find.text('Включить уведомления'));
    expect(find.text('Выключить уведомления'), findsOneWidget);
  }, variant: ios);
  testWidgets(
    'owner invites a contact, invitation is visible in recipient chat',
    (t) async {
      await open(t);
      await tap(t, find.text('Команда студии'));
      await tap(t, find.text('Команда студии'));
      await tap(t, find.byTooltip('Управление'));
      await tap(t, find.text('Пригласить участника'));
      await tap(t, find.text('Алексей'));
      await tap(t, find.text('Отправить приглашения'));
      await tap(t, find.byTooltip('Назад'));
      await tap(t, find.byTooltip('Назад'));
      await tap(t, find.text('Алексей'));
      expect(find.text('Приглашение в сообщество'), findsOneWidget);
      await tap(t, find.text('Открыть'));
      expect(find.text('Команда студии'), findsOneWidget);
    },
    variant: ios,
  );
  testWidgets('received invitation joins a demo group', (t) async {
    await open(t);
    await tap(t, find.text('Елена'));
    await tap(t, find.text('Вступить'));
    expect(find.text('Прогулки по городу'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
  }, variant: ios);
  testWidgets('reply, edit, reopen, delete in local dialog', (t) async {
    await open(t);
    await tap(t, find.text('Анна Петрова'));
    Future<void> action(String message, String label) async {
      await t.longPress(find.text(message));
      await t.pumpAndSettle();
      await tap(t, find.text(label));
    }

    Future<void> send(String text) async {
      await t.enterText(find.byType(TextField), text);
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Отправить'));
    }

    const question = 'Встретимся у входа в семь?';
    await action(question, 'Ответить');
    await send('Да');
    await action('Да', 'Редактировать');
    await send('Буду в семь');
    await tap(t, find.byTooltip('Назад'));
    await tap(t, find.text('Анна Петрова'));
    expect(find.text('↩ $question'), findsOneWidget);
    await action('Буду в семь', 'Удалить у всех');
    await tap(t, find.text('Удалить'));
    expect(find.text('Буду в семь'), findsNothing);
  }, variant: ios);

  testWidgets('blocking a contact removes composer until unblocked', (t) async {
    await open(t);
    await tap(t, find.text('Анна Петрова'));
    await tap(t, find.text('Анна Петрова'));
    await tap(t, find.byTooltip('Меню профиля'));
    await tap(t, find.text('Заблокировать'));
    await tap(t, find.byTooltip('Назад'));
    expect(find.byType(TextField), findsNothing);
    await tap(t, find.text('Разблокировать'));
    expect(find.byType(TextField), findsOneWidget);
  }, variant: ios);
  testWidgets('demo deletion with local code asks for new name on next login', (
    t,
  ) async {
    await open(t);
    await tap(t, find.text('Профиль'));
    await tap(t, find.byTooltip('Редактировать профиль'));
    await t.drag(find.byType(Scrollable).first, const Offset(0, -600));
    await t.pumpAndSettle();
    await tap(t, find.text('Удалить аккаунт'));
    await tap(t, find.text('Продолжить'));
    await t.enterText(find.byType(TextField), '123456');
    await t.pumpAndSettle();
    await tap(t, find.widgetWithText(FilledButton, 'Удалить аккаунт'));
    expect(find.text('Вход в Vibic'), findsOneWidget);
    await t.enterText(find.byType(TextField), '9005550101');
    await tap(t, find.text('Продолжить'));
    await t.enterText(find.byType(TextField), '123456');
    await t.pumpAndSettle();
    expect(find.text('Как вас зовут?'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Иван');
    await tap(t, find.text('Продолжить'));
    await tap(t, find.text('Профиль'));
    expect(find.text('Иван'), findsOneWidget);
    expect(find.text('username'), findsNothing);
  }, variant: ios);
  if (const bool.fromEnvironment('VIBIC_SIMULATOR')) {
    testWidgets(
      'holding and sliding up locks the preview without sending media',
      (t) async {
        await open(t);
        await tap(t, find.text('Анна Петрова'));
        final camera = find.byWidgetPredicate(
          (w) => w is RecordingGestureButton && w.icon == 'camera',
        );
        final hold = await t.startGesture(t.getCenter(camera));
        await t.pump(const Duration(milliseconds: 250));
        await t.pump(const Duration(milliseconds: 230));
        final start = circle(t);
        await hold.moveBy(const Offset(0, -85));
        await t.pump(const Duration(milliseconds: 200));
        await hold.up();
        await t.pumpAndSettle();
        expect(circle(t).width, greaterThan(start.width));
        expect(find.text('Симулятор · без записи'), findsOneWidget);
        await tap(t, find.text('Закрыть'));
        expect(find.byType(VideoNoteEntrance), findsNothing);
        expect(camera, findsOneWidget);
      },
      variant: ios,
    );
  }
}
