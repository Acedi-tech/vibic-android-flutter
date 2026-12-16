import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/compact_chat_header.dart';
import 'package:vibic_flutter_preview/conversation.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';
import 'package:vibic_flutter_preview/demo_space.dart';
import 'package:vibic_flutter_preview/theme.dart';

Future<void> openChat(
  WidgetTester t,
  PreviewChat chat, {
  Brightness brightness = Brightness.dark,
  double width = 390,
  double scale = 1,
  bool preview = true,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 844);
  t.view.padding = const FakeViewPadding(top: 44, bottom: 20);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetPadding);
  await t.pumpWidget(
    MaterialApp(
      theme: vibicTheme(
        brightness: brightness,
        palette: brightness == Brightness.dark
            ? const VibicPalette.dark()
            : const VibicPalette.light(),
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: ConversationScreen(
        previewHeader: preview,
        chat: chat,
        sent: const [],
        pinnedIndices: [],
        space: DemoSpace(),
        onForward: (_) {},
        onSend: (_) {},
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  for (final fromProfile in [false, true]) {
    testWidgets(
      'opening, clearing and closing search preserve the same scrolled history, profile=$fromProfile',
      (t) async {
        final chat = PreviewChat(
          name: 'Анна',
          preview: '',
          time: '',
          messages: [
            for (var i = 0; i < 45; i++)
              PreviewMessage('Сообщение $i', '12:00'),
          ],
        );
        await openChat(t, chat, brightness: Brightness.light);
        addTearDown(t.view.resetViewInsets);
        final list = find.byType(ListView);
        final controller = t.widget<ListView>(list).controller!;
        controller.jumpTo(fromProfile ? 85 : 480);
        await t.pumpAndSettle();
        final row = [for (var i = 0; i < 45; i++) find.text('Сообщение $i')]
            .firstWhere(
              (m) =>
                  m.evaluate().isNotEmpty &&
                  t.getTopLeft(m).dy > 140 &&
                  t.getTopLeft(m).dy < 280,
            );
        final y = t.getTopLeft(row).dy;
        final pos = controller.position;
        Future<void> tap(Finder f) async {
          await t.tap(f);
          await t.pumpAndSettle();
        }

        if (fromProfile) {
          await tap(find.text(chat.name));
          await tap(find.byTooltip('Поиск в переписке'));
        } else {
          await tap(find.byTooltip('Меню чата'));
          await tap(find.text('Поиск'));
        }
        expect(find.text('Поиск в переписке'), findsOneWidget);
        expect(controller.position, same(pos));
        expect(t.getTopLeft(row).dy, closeTo(y, 1));
        t.view.viewInsets = const FakeViewPadding(bottom: 310);
        await t.pumpAndSettle();
        expect(t.getTopLeft(row).dy, closeTo(y, 1));
        await t.enterText(find.byType(TextField), 'нет такого сообщения');
        await t.pumpAndSettle();
        expect(find.text('Сообщения не найдены'), findsOneWidget);
        await tap(find.byTooltip('Очистить поиск'));
        expect(t.getTopLeft(row).dy, closeTo(y, 1));
        expect(controller.position, same(pos));
        if (fromProfile) {
          // Android keeps the IME visible while the search route pops.
          await tap(find.byTooltip('Назад').last);
          expect(controller.offset, closeTo(85, 1));
          t.view.viewInsets = const FakeViewPadding(bottom: 155);
          await t.pump();
        }
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        if (!fromProfile) await tap(find.byTooltip('Назад').last);
        expect(t.getTopLeft(row).dy, closeTo(y, 1));
        expect(controller.position, same(pos));
        expect(find.byTooltip('Меню чата'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }

  for (final b in Brightness.values) {
    testWidgets(
      'profile controls have contrasting icons on both surfaces in ${b.name}',
      (t) async {
        await openChat(t, demoChats.first, brightness: b);
        await t.tap(find.text(demoChats.first.name));
        await t.pumpAndSettle();
        final palette = b == Brightness.light
            ? const VibicPalette.light()
            : const VibicPalette.dark();
        final ink = palette[VibicColor.backIcon];
        for (final key in [
          'profile-back',
          'profile-search',
          'profile-chat',
          'profile-bell',
        ]) {
          final asset = find.byWidgetPredicate(
            (w) => w is AssetIcon && w.name == key,
          );
          final svg = t.widget<SvgPicture>(
            find.descendant(of: asset, matching: find.byType(SvgPicture)),
          );
          expect(
            svg.colorFilter,
            ColorFilter.mode(ink, BlendMode.srcIn),
            reason: key,
          );
          final surface =
              palette[key == 'profile-back' || key == 'profile-search'
                  ? VibicColor.chatMenu
                  : VibicColor.surface];
          final a = ink.computeLuminance() + .05;
          final bkg = surface.computeLuminance() + .05;
          expect(
            a > bkg ? a / bkg : bkg / a,
            greaterThanOrEqualTo(4.5),
            reason: key,
          );
        }
        await t.tap(find.text('Звук'));
        await t.pumpAndSettle();
        expect(
          t.widget<Icon>(find.byIcon(Icons.notifications_off_outlined)).color,
          ink,
        );
        expect(find.text('Без звука'), findsOneWidget);
      },
    );
    testWidgets(
      '06 centers the peer below the cutout and opens the profile in ${b.name}',
      (t) async {
        final chat = demoChats.first;
        await openChat(t, chat, brightness: b);
        expect(t.getTopLeft(find.byType(CompactChatHeader)).dy, 0);
        expect(
          t.getTopLeft(find.byTooltip('Меню чата')).dy,
          greaterThanOrEqualTo(44),
        );
        expect(
          t.getCenter(find.byTooltip('Меню чата')).dy,
          t.getCenter(find.byTooltip('Назад')).dy,
        );
        expect(find.byKey(const ValueKey('chat-online')), findsOneWidget);
        expect(find.bySemanticsLabel('${chat.name}, в сети'), findsOneWidget);
        await t.tap(find.text(chat.name));
        await t.pumpAndSettle();
        expect(find.text('В сети'), findsOneWidget);
        await t.tap(find.byTooltip('Назад'));
        await t.pumpAndSettle();
        expect(find.byType(CompactChatHeader), findsOneWidget);
      },
    );
  }

  testWidgets('offline peer and large names leave room for menu and back', (
    t,
  ) async {
    const offline = PreviewChat(
      name: 'Очень длинное имя собеседника',
      preview: '',
      time: '',
    );
    await openChat(t, offline, width: 320, scale: 1.6);
    expect(find.byKey(const ValueKey('chat-online')), findsNothing);
    expect(
      t.getTopLeft(find.text(offline.name)).dx,
      greaterThan(t.getTopRight(find.byTooltip('Назад')).dx),
    );
    expect(
      t.getTopRight(find.text(offline.name)).dx,
      lessThanOrEqualTo(t.getTopLeft(find.byTooltip('Меню чата')).dx),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('menu updates notifications and opens search', (t) async {
    await openChat(t, demoChats.first);
    Future<void> tap(Finder button) async {
      await t.tap(button);
      await t.pumpAndSettle();
    }

    await tap(find.byTooltip('Меню чата'));
    await tap(find.text('Выключить уведомления'));
    await tap(find.byTooltip('Меню чата'));
    expect(find.text('Включить уведомления'), findsOneWidget);
    await tap(find.text('Поиск'));
    expect(find.byType(CompactChatHeader), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('shared version retains the approved header by default', (
    t,
  ) async {
    await openChat(t, demoChats.first, preview: false);
    expect(find.byType(CompactChatHeader), findsNothing);
    expect(find.text('в сети'), findsOneWidget);
  });
  testWidgets('community keeps participant details in preview', (t) async {
    await openChat(t, demoChats[1]);
    expect(find.byType(CompactChatHeader), findsNothing);
    expect(find.byTooltip('Меню чата'), findsOneWidget);
  });
}
