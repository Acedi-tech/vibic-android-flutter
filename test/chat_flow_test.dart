import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/chat_recording.dart';
import 'package:vibic_flutter_preview/chat_playback.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vibic_flutter_preview/conversation.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';
import 'package:vibic_flutter_preview/login.dart';
import 'package:vibic_flutter_preview/main.dart';
import 'package:vibic_flutter_preview/new_chat.dart';
import 'package:vibic_flutter_preview/photo_viewer.dart';
import 'package:vibic_flutter_preview/theme.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'video note has a single legible control and time on $brightness',
      (tester) async {
        final playback = ChatPlayback(onError: () => fail('no autoplay'));
        addTearDown(playback.dispose);
        final colors = brightness == Brightness.light
            ? const VibicPalette.light()
            : const VibicPalette.dark();
        await tester.pumpWidget(
          MaterialApp(
            theme: vibicTheme(brightness: brightness, palette: colors),
            home: Center(
              child: SizedBox.square(
                dimension: 220,
                child: VideoNoteBubble(
                  playback: playback,
                  message: const PreviewMessage(
                    'Видеосообщение',
                    '10:11',
                    type: MessageType.videoNote,
                    mediaId: 'clip',
                    duration: Duration(seconds: 7),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.byIcon(Icons.videocam_outlined), findsNothing);
        final button = tester.widget<IconButton>(find.byType(IconButton));
        expect(button.color, colors[VibicColor.playIcon]);
        final time = tester.widget<Text>(find.text('0:07 · 10:11'));
        final foreground = time.style!.color!;
        final background = Color.alphaBlend(
          const Color(0xcb141315),
          Colors.white,
        );
        final contrast =
            (foreground.computeLuminance() + 0.05) /
            (background.computeLuminance() + 0.05);
        expect(contrast, greaterThanOrEqualTo(4.5));
      },
    );
  }

  testWidgets('system navigation shows the app background', (tester) async {
    await tester.pumpWidget(const VibicApp());

    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byWidgetPredicate(
        (widget) => widget is AnnotatedRegion<SystemUiOverlayStyle>,
      ),
    );

    expect(region.value.systemNavigationBarColor, Colors.transparent);
    expect(region.value.systemNavigationBarDividerColor, Colors.transparent);
    expect(region.value.systemNavigationBarContrastEnforced, isFalse);
    expect(region.value.systemNavigationBarIconBrightness, Brightness.light);
    expect(
      (region.child as ColoredBox).color,
      Theme.of(tester.element(find.byType(LoginScreen)))
          .scaffoldBackgroundColor,
    );
  });

  testWidgets('login uses the active Vibic palette', (tester) async {
    const heading = 'Вход в Vibic';
    await tester.pumpWidget(const VibicApp());

    expect(
      tester.widget<Text>(find.text(heading)).style?.color,
      const Color(0xffc79af9),
    );
    expect(
      Theme.of(tester.element(find.text(heading))).brightness,
      Brightness.dark,
    );

    const titleColor = Color(0xff472385);
    const backgroundColor = Color(0xfffaf8ff);
    await tester.pumpWidget(
      MaterialApp(
        theme: vibicTheme(
          brightness: Brightness.light,
          palette: VibicPalette({
            VibicColor.loginTitle: titleColor,
            VibicColor.background: backgroundColor,
          }),
        ),
        home: const LoginScreen(),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(find.text(heading)).style?.color, titleColor);
    expect(
      Theme.of(tester.element(find.text(heading))).scaffoldBackgroundColor,
      backgroundColor,
    );
  });

  Future<void> openPreview(
    WidgetTester tester, {
    double width = 390,
    Stream<int>? keyboardTargets,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(VibicApp(keyboardTargets: keyboardTargets));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '9990000000');
    await tester.tap(find.text('Продолжить'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '123456');
    await tester.pumpAndSettle();
  }

  testWidgets('folder edits and deletion only change chat membership', (
    t,
  ) async {
    await openPreview(t);
    Future<void> tap(String text) async {
      final f = find.text(text);
      await t.ensureVisible(f.first);
      await t.pumpAndSettle();
      await t.tap(f.first);
      await t.pumpAndSettle();
    }

    Future<void> manage() async {
      await t.tap(find.byTooltip('Папки чатов'));
      await t.pumpAndSettle();
    }

    Future<void> back() async {
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    }

    await manage();
    await tap('Создать папку');
    expect(find.text('Редакция'), findsNothing);
    await t.enterText(find.byType(TextField), 'Все');
    await tap('Сохранить');
    expect(find.text('Это название уже занято'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Работа');
    await tap('Анна Петрова');
    await tap('Сохранить');
    await back();
    await tap('Работа');
    expect(find.text('Анна Петрова'), findsOneWidget);
    expect(find.text('Команда студии'), findsNothing);
    await manage();
    await tap('Работа');
    await t.enterText(find.byType(TextField), 'Студия');
    await tap('Команда студии');
    await tap('Сохранить');
    await back();
    expect(find.text('Команда студии'), findsOneWidget);
    await manage();
    await tap('Студия');
    await tap('Удалить папку');
    await tap('Удалить');
    await back();
    expect(find.text('Студия'), findsNothing);
    expect(find.text('Анна Петрова'), findsOneWidget);
    expect(find.text('Команда студии'), findsOneWidget);
  });

  testWidgets('photo zoom, pan and swipe to dismiss', (t) async {
    await openPreview(t);
    await t.tap(find.text('Анна Петрова'));
    await t.pumpAndSettle();
    await t.tap(
      find.byWidgetPredicate(
        (w) => w is Image && w.semanticLabel == 'Фото из переписки',
      ),
    );
    await t.pumpAndSettle();
    final viewer = find.byType(InteractiveViewer);
    final controller = t
        .widget<InteractiveViewer>(viewer)
        .transformationController!;
    Future<void> doubleTap() async {
      await t.tap(viewer);
      await t.pump(const Duration(milliseconds: 60));
      await t.tap(viewer);
      await t.pumpAndSettle();
    }

    await doubleTap();
    expect(controller.value.getMaxScaleOnAxis(), closeTo(3, .01));
    await t.drag(viewer, const Offset(0, 200));
    await t.pumpAndSettle();
    expect(find.byType(PhotoViewer), findsOneWidget);
    await doubleTap();
    expect(controller.value.getMaxScaleOnAxis(), closeTo(1, .01));
    await t.drag(viewer, const Offset(0, 230));
    await t.pumpAndSettle();
    expect(find.byType(PhotoViewer), findsNothing);
  });

  testWidgets('tapping text or a vertical swipe dismisses the iOS keyboard', (
    t,
  ) async {
    await t.pumpWidget(const VibicApp());
    await t.pumpAndSettle();
    for (final swipe in [false, true]) {
      await t.showKeyboard(find.byType(TextField));
      expect(t.testTextInput.isVisible, isTrue);
      if (swipe) {
        await t.drag(find.text('Вход в Vibic'), const Offset(0, 50));
      } else {
        await t.tap(find.text('Вход в Vibic'));
      }
      await t.pumpAndSettle();
      expect(t.testTextInput.isVisible, isFalse);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  testWidgets('photos open full screen and can be forwarded from the viewer', (
    tester,
  ) async {
    await openPreview(tester);
    await tester.tap(find.text('Анна Петрова'));
    await tester.pumpAndSettle();
    final photo = find.byWidgetPredicate(
      (widget) =>
          widget is Image && widget.semanticLabel == 'Фото из переписки',
    );
    await tester.tap(photo);
    await tester.pumpAndSettle();

    expect(find.byType(PhotoViewer), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Сегодня, 14:21'), findsOneWidget);
    expect(find.byTooltip('Скачать фото'), findsOneWidget);

    await tester.tap(find.byTooltip('Переслать фото'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Команда студии'));
    await tester.pumpAndSettle();
    expect(find.text('Переслано · Анна Петрова'), findsOneWidget);
    expect(find.byType(PhotoViewer), findsNothing);
  });

  testWidgets('recording tracks a hold, drag and release outside the button', (
    tester,
  ) async {
    final events = <Object>[];
    const label = 'Записать';
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RecordingGestureButton(
            label: label,
            icon: 'mic',
            onHint: () => events.add('hint'),
            onHold: () => events.add('hold'),
            onDrag: events.add,
            onRelease: () => events.add('release'),
            onCancel: () => events.add('cancel'),
            onHandsFree: () => events.add('hands-free'),
          ),
        ),
      ),
    );
    final button = find.byType(RecordingGestureButton);
    await tester.tap(button);
    expect(events, ['hint']);
    events.clear();

    final pointer = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 250));
    await pointer.moveBy(const Offset(0, -65));
    await pointer.up();
    expect(events, ['hold', const Offset(0, -65), 'release']);
  });

  testWidgets('swiping up lifts the record control before locking it', (
    tester,
  ) async {
    final recorder = ChatRecorder(onSend: (_) {}, onError: (_) {})
      ..type = MessageType.voice;
    addTearDown(recorder.dispose);
    recorder.drag(const Offset(0, -25));
    expect(recorder.lift, greaterThan(0));
    expect(recorder.locked, isFalse);
    recorder.drag(const Offset(0, -60));
    recorder.release();
    expect(recorder.lift, 1);
    expect(recorder.locked, isFalse);
    await tester.pump(ChatRecorder.lockLiftDuration);
    expect(recorder.locked, isTrue);
  });

  testWidgets('a personal chat header opens the contact profile', (
    tester,
  ) async {
    await openPreview(tester);
    await tester.tap(find.text('Анна Петрова'));
    await tester.pumpAndSettle();
    expect(find.byType(RecordingGestureButton), findsNWidgets(2));

    await tester.tap(find.text('Анна Петрова'));
    await tester.pumpAndSettle();
    expect(find.text('@anna_petrova'), findsOneWidget);
    expect(find.text('Горы, плёночная камера и прогулки.'), findsOneWidget);
    await tester.tap(find.text('Файлы'));
    await tester.pumpAndSettle();
    expect(find.text('Маршрут.pdf'), findsOneWidget);
    await tester.tap(find.text('Добавить в контакты'));
    await tester.pumpAndSettle();
    expect(find.text('В контактах'), findsOneWidget);

    await tester.tap(find.text('Чат'));
    await tester.pumpAndSettle();
    expect(find.text('Встретимся у входа в семь?'), findsOneWidget);
    await tester.tap(find.text('Анна Петрова'));
    await tester.pumpAndSettle();
    expect(find.text('В контактах'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'invalid phone and code can be corrected; editing keeps the number',
    (tester) async {
      await tester.pumpWidget(const VibicApp());
      await tester.tap(find.text('Продолжить'));
      await tester.pumpAndSettle();
      expect(find.text('Введите 10 цифр после +7'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '+7 999 000-00-00');
      await tester.tap(find.text('Продолжить'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '000000');
      await tester.pump();
      expect(find.text('Неверный код. Попробуйте 123456.'), findsOneWidget);
      await tester.tap(find.text('Изменить номер'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '999 000-00-00',
      );
    },
  );
  testWidgets('new chat opens from the plus button and can message a contact', (
    tester,
  ) async {
    await openPreview(tester);
    await tester.tap(find.byTooltip('Новый чат'));
    await tester.pumpAndSettle();

    expect(find.text('Новый чат'), findsOneWidget);
    expect(find.text('Сообщество'), findsOneWidget);
    expect(find.text('Вайб'), findsOneWidget);
    expect(find.text('была сегодня в 10:08'), findsOneWidget);
    expect(tester.getTopLeft(find.byType(TextField)), const Offset(16, 97));
    expect(tester.getSize(find.byType(TextField)), const Size(358, 42));

    await tester.enterText(find.byType(TextField), '  МАРИЯ ');
    await tester.pumpAndSettle();
    expect(find.text('Анна Петрова'), findsNothing);
    await tester.tap(find.text('Мария'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Привет, Мария!');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    expect(find.text('Привет, Мария!'), findsOneWidget);
  });

  testWidgets('creation cards stay symmetric when a title wraps', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    for (final (width, textScale) in [(390.0, 1.0), (320.0, 1.5)]) {
      tester.view.physicalSize = Size(width, 844);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      await tester.pumpWidget(
        MaterialApp(
          theme: vibicTheme(
            brightness: Brightness.dark,
            palette: const VibicPalette.dark(),
          ),
          home: const NewChatScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final communityTitle = find.text('Сообщество');
      final vibeTitle = find.text('Вайб');
      final communityCard = tester.getRect(
        find.ancestor(of: communityTitle, matching: find.byType(InkWell)),
      );
      final vibeCard = tester.getRect(
        find.ancestor(of: vibeTitle, matching: find.byType(InkWell)),
      );
      expect(communityCard.size, vibeCard.size);
      expect(communityCard.top, vibeCard.top);
      expect(vibeCard.left - communityCard.right, 10);
      expect(communityCard.left, width - vibeCard.right);
      expect(tester.widget<Text>(communityTitle).textAlign, TextAlign.start);
      expect(tester.widget<Text>(vibeTitle).textAlign, TextAlign.start);
      expect(tester.getTopLeft(communityTitle).dx - communityCard.left, 17);
      expect(tester.getTopLeft(vibeTitle).dx - vibeCard.left, 17);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('search works within the selected chat filter', (tester) async {
    await openPreview(tester, width: 320);
    expect(find.text('Анна Петрова'), findsOneWidget);
    expect(find.text('Команда студии'), findsOneWidget);

    await tester.tap(find.text('Сообщества'));
    await tester.pumpAndSettle();
    expect(find.text('Анна Петрова'), findsNothing);
    expect(find.text('Команда студии'), findsOneWidget);

    final search = find.byType(TextField);
    await tester.enterText(search, '  ПЛАНЫ  ');
    await tester.pumpAndSettle();
    expect(find.text('Планы на выходные'), findsOneWidget);
    expect(find.text('Команда студии'), findsNothing);

    await tester.tap(find.text('Личные'));
    await tester.pumpAndSettle();
    expect(find.text('Чаты не найдены'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final type in [MessageType.voice, MessageType.videoNote]) {
    testWidgets('short $type feedback stays above the composer and expires', (
      t,
    ) async {
      await openPreview(t, width: 320);
      await t.tap(find.text('Команда студии'));
      await t.pumpAndSettle();
      final input = find.byType(TextField);
      final original = t.getRect(input);
      await t.tap(
        find
            .byType(RecordingGestureButton)
            .at(type == MessageType.voice ? 1 : 0),
      );
      await t.pumpAndSettle();
      expect(find.text('Удерживай кнопку для записи'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await t.pump(const Duration(seconds: 1));
      // Finish a zero-length capture without opening device hardware.
      final recorder = t
          .widgetList<ListenableBuilder>(find.byType(ListenableBuilder))
          .map((w) => w.listenable)
          .whereType<ChatRecorder>()
          .single;
      recorder.type = type;
      await recorder.finish(send: true);
      await t.pumpAndSettle();
      final notice = find.text('Запись слишком короткая.');
      expect(find.text('Удерживай кнопку для записи'), findsNothing);
      expect(t.getRect(input), original);
      expect(t.getBottomLeft(notice).dy, lessThan(original.top));
      expect(
        t.getBottomLeft(find.text('13:15')).dy,
        lessThan(t.getTopLeft(notice).dy),
      );
      await t.tap(input);
      t.view.viewInsets = const FakeViewPadding(bottom: 310);
      addTearDown(t.view.resetViewInsets);
      await t.pumpAndSettle();
      expect(t.getBottomLeft(notice).dy, lessThan(t.getTopLeft(input).dy));
      expect(find.byType(SnackBar), findsNothing);
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
      expect(notice, findsNothing);
    }, variant: TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS}));
  }

  testWidgets('message hint stays centered before and after focus', (
    tester,
  ) async {
    await openPreview(tester);
    await tester.tap(find.text('Команда студии'));
    await tester.pumpAndSettle();

    void expectCenteredHint() {
      expect(
        tester.getCenter(find.text('Сообщение')).dy,
        closeTo(tester.getCenter(find.byType(TextField)).dy, 1),
      );
    }

    expectCenteredHint();
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expectCenteredHint();
  });

  testWidgets('short outgoing messages stay compact above the keyboard', (
    tester,
  ) async {
    await openPreview(tester);
    await tester.tap(find.text('Команда студии'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();

    final composer = find.ancestor(
      of: find.byType(TextField),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).color ==
                VibicColor.composer.dark.withValues(alpha: 0.88),
      ),
    );
    expect(tester.getRect(composer).bottom, 844 - 300 - 16);
    expect(tester.getRect(find.byType(ListView)).bottom, 844 - 300);

    const message = 'Привет';
    await tester.enterText(find.byType(TextField), message);
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pumpAndSettle();

    final bubble = find.ancestor(
      of: find.text(message),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).color ==
                VibicColor.outgoingBubble.dark,
      ),
    );
    final bubbleRect = tester.getRect(bubble);
    expect(bubbleRect.width, lessThan(150));
    expect(bubbleRect.right, 390 - 16);
    expect(tester.getTopLeft(composer).dy - bubbleRect.bottom, 24);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'opening the keyboard reveals the latest message and keeps focus',
    (tester) async {
      await openPreview(tester);
      await tester.tap(find.text('Анна Петрова'));
      await tester.pumpAndSettle();

      final history = find.byType(ListView);
      final input = find.byType(TextField);
      final latest = find.text('Встретимся у входа в семь?');
      final editable = find.byType(EditableText);
      final controller = tester.widget<ListView>(history).controller!;
      addTearDown(tester.view.resetViewInsets);

      await tester.tap(input);
      final closedMessageBottom = tester.getBottomLeft(latest).dy;
      final closedInputBottom = tester.getBottomLeft(input).dy;
      for (final inset in [8.0, 21.0, 22.0, 32.0, 120.0, 300.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        expect(controller.position.extentBefore, 0);
        // At rest the composer clears the screen edge by 37 dp; it starts
        // following the keyboard when there is only the 16 dp gap left.
        final movement = inset > 21 ? inset - 21 : 0;
        expect(tester.getBottomLeft(latest).dy, closedMessageBottom - movement);
        expect(tester.getBottomLeft(input).dy, closedInputBottom - movement);
        expect(
          tester.getBottomLeft(latest).dy,
          lessThan(tester.getTopLeft(input).dy),
        );
      }

      final beforeFinalInset = tester.getBottomLeft(input).dy;
      tester.view.viewInsets = const FakeViewPadding(bottom: 316);
      await tester.pump();
      expect(tester.getBottomLeft(input).dy, beforeFinalInset);
      await tester.pump(const Duration(milliseconds: 20));
      final duringFinalInset = tester.getBottomLeft(input).dy;
      expect(duringFinalInset, lessThan(beforeFinalInset));
      expect(duringFinalInset, greaterThan(beforeFinalInset - 16));
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(input).dy, beforeFinalInset - 16);

      await tester.drag(history, const Offset(0, 150));
      await tester.pumpAndSettle();
      expect(controller.position.extentBefore, greaterThan(0));
      expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);

      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      expect(controller.position.extentBefore, greaterThan(0));

      await tester.drag(history, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.enterText(input, 'Сообщение с клавиатуры');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(find.text('Сообщение с клавиатуры'), findsOneWidget);
      expect(controller.position.extentBefore, 0);
      expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    },
  );

  testWidgets('opening and closing the keyboard preserves an older message', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      MaterialApp(
        home: ConversationScreen(
          chat: PreviewChat(
            name: 'Длинная переписка',
            preview: '',
            time: '',
            messages: List.generate(
              32,
              (i) => PreviewMessage('Сообщение $i', '12:00'),
            ),
          ),
          sent: const [],
          pinnedIndices: [],
          onSend: (_) {},
          onForward: (_) {},
        ),
      ),
    );
    final history = find.byType(ListView);
    final controller = tester.widget<ListView>(history).controller!;
    controller.jumpTo(540);
    await tester.pumpAndSettle();
    final anchor = [for (var i = 0; i < 32; i++) find.text('Сообщение $i')]
        .firstWhere(
          (message) =>
              message.evaluate().isNotEmpty &&
              tester.getTopLeft(message).dy > 125 &&
              tester.getTopLeft(message).dy < 240,
        );
    final initialY = tester.getTopLeft(anchor).dy;
    await tester.tap(find.byType(TextField));
    for (final inset in [8.0, 32.0, 120.0, 300.0, 120.0, 32.0, 0.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(anchor).dy, closeTo(initialY, 1));
      expect(controller.position.extentBefore, greaterThan(0));
    }
  });

  testWidgets(
    'Android chat uses the keyboard destination from the first frame',
    (tester) async {
      final targets = StreamController<int>.broadcast();
      addTearDown(targets.close);
      addTearDown(tester.view.resetViewInsets);
      await openPreview(tester, keyboardTargets: targets.stream);
      await tester.tap(find.text('Анна Петрова'));
      await tester.pumpAndSettle();

      final input = find.byType(TextField);
      final latest = find.text('Встретимся у входа в семь?');
      final closedInput = tester.getBottomLeft(input).dy;
      final closedMessage = tester.getBottomLeft(latest).dy;
      await tester.tap(input);
      targets.add(300);
      await tester.pump();
      final openInput = tester.getBottomLeft(input).dy;
      final openMessage = tester.getBottomLeft(latest).dy;
      expect(closedInput - openInput, 279);
      expect(closedMessage - openMessage, 279);

      for (final inset in [24.0, 160.0, 300.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump();
        expect(tester.getBottomLeft(input).dy, openInput);
        expect(tester.getBottomLeft(latest).dy, openMessage);
      }

      targets.add(0);
      await tester.pump();
      for (final inset in [300.0, 160.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump();
        expect(tester.getBottomLeft(input).dy, closedInput);
        expect(tester.getBottomLeft(latest).dy, closedMessage);
      }
    },
  );

  testWidgets('opening a chat and sending text updates the preview', (
    tester,
  ) async {
    await openPreview(tester);
    await tester.tap(find.text('Анна Петрова'));
    await tester.pumpAndSettle();
    expect(find.text('в сети'), findsOneWidget);
    expect(find.text('Встретимся у входа в семь?'), findsOneWidget);
    expect(find.byTooltip('Отправить'), findsNothing);

    await tester.enterText(find.byType(TextField), '  До встречи!  ');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pumpAndSettle();
    expect(find.text('До встречи!'), findsOneWidget);

    await tester.tap(find.byTooltip('Назад'));
    await tester.pumpAndSettle();
    expect(find.text('До встречи!'), findsOneWidget);

    await tester.tap(find.text('Анна Петрова'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('До встречи!'),
      160,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('До встречи!'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'forwarding opens the destination and keeps the original author',
    (tester) async {
      await openPreview(tester);
      await tester.tap(find.text('Анна Петрова'));
      await tester.pumpAndSettle();
      const text = 'Нашла классный маршрут на выходные. Посмотри!';
      await tester.longPress(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Переслать'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'несуществующий');
      await tester.pumpAndSettle();
      expect(find.text('Чаты не найдены'), findsOneWidget);
      expect(find.text('Попробуйте другое название'), findsOneWidget);
      await tester.tap(find.byTooltip('Очистить поиск'));
      await tester.pumpAndSettle();
      expect(find.text('Команда студии'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'команда');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Команда студии'));
      await tester.pumpAndSettle();
      expect(find.text('Переслано · Анна Петрова'), findsOneWidget);
      expect(find.text(text), findsOneWidget);
      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a pinned message survives reopening the chat and can be unpinned',
    (tester) async {
      await openPreview(tester);
      final anna = find.text('Анна Петрова');
      await tester.tap(anna);
      await tester.pumpAndSettle();
      await tester.longPress(
        find.text('Нашла классный маршрут на выходные. Посмотри!'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Закрепить'));
      await tester.pumpAndSettle();
      expect(find.text('Закреплённое сообщение'), findsOneWidget);
      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      await tester.tap(anna);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Открепить сообщение'));
      await tester.pumpAndSettle();
      expect(find.text('Закреплённое сообщение'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
