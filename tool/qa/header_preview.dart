import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';
import 'package:vibic_flutter_preview/contact_profile.dart';
import 'package:vibic_flutter_preview/theme.dart';

import '../../test/compact_chat_header_test.dart' show openChat;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'MaterialIcons']) {
      final file = font == 'Inter'
          ? 'assets/Inter.ttf'
          : 'fonts/MaterialIcons-Regular.otf';
      final loader = FontLoader(font)..addFont(rootBundle.load(file));
      await loader.load();
    }
  });
  for (final b in Brightness.values) {
    testWidgets('render profile ${b.name}', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          theme: vibicTheme(
            brightness: b,
            palette: b == Brightness.light
                ? const VibicPalette.light()
                : const VibicPalette.dark(),
          ),
          home: ContactProfileScreen(
            chat: const PreviewChat(
              name: 'Васян',
              initials: 'В',
              preview: '',
              time: '',
            ),
            messages: const [],
            contactAdded: false,
            muted: false,
            onContactChanged: null,
            onMuteChanged: (_) async {},
            onSearch: (_) async => null,
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Вайбы'));
      await t.pumpAndSettle();
      final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      await t.runAsync(() async {
        final layer = boundary.debugLayer! as OffsetLayer;
        final image = await layer.toImage(
          const Rect.fromLTWH(0, 0, 390, 415),
          pixelRatio: 2,
        );
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('build/profile-${b.name}.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    });
    testWidgets('render header ${b.name}', (t) async {
      final peer = demoChats.first;
      final chat = PreviewChat(
        name: peer.name,
        image: peer.image,
        preview: '',
        time: '',
        online: true,
        messages: [
          ...peer.messages,
          for (var i = 0; i < 6; i++) PreviewMessage('text $i', '15:00'),
        ],
      );
      await openChat(t, chat, brightness: b);
      await t.runAsync(() async {
        for (final asset in ['anna.png', 'mountains.png']) {
          await precacheImage(
            AssetImage('assets/$asset'),
            t.element(find.byType(Scaffold)),
          );
        }
      });
      await t.pumpAndSettle();
      final photo = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            (w.image as AssetImage).assetName == 'assets/mountains.png',
      );
      final scroll = t.widget<ListView>(find.byType(ListView)).controller!;
      scroll.jumpTo(scroll.offset + 10 - t.getTopLeft(photo).dy);
      await t.pumpAndSettle();
      expect(t.getTopLeft(photo).dy, closeTo(10, 1));
      final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      await t.runAsync(() async {
        final layer = boundary.debugLayer! as OffsetLayer;
        final image = await layer.toImage(
          const Rect.fromLTWH(0, 0, 390, 410),
          pixelRatio: 2,
        );
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('build/header-${b.name}.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    });
  }
}
