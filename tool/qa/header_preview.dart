import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/demo_chats.dart';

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
    testWidgets('render header ${b.name}', (t) async {
      await openChat(t, demoChats.first, brightness: b);
      await t.runAsync(() async {
        for (final asset in ['anna.png', 'mountains.png']) {
          await precacheImage(
            AssetImage('assets/$asset'),
            t.element(find.byType(Scaffold)),
          );
        }
      });
      await t.pumpAndSettle();
      final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('build/header-${b.name}.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    });
  }
}
