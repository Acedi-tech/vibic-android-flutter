import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vibic_flutter_preview/chats.dart';
import 'package:vibic_flutter_preview/theme.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('227:2 confines iOS glass to the pill in $brightness', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final theme = vibicTheme(
        brightness: brightness,
        palette: brightness == Brightness.dark
            ? const VibicPalette.dark()
            : const VibicPalette.light(),
      );
      Future<void> pump(TargetPlatform platform) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme.copyWith(platform: platform),
            home: const ChatsScreen(),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pump(TargetPlatform.iOS);
      final glass = find.ancestor(
        of: find.text('Профиль'),
        matching: find.byType(BackdropFilter),
      );
      expect(glass, findsOneWidget);
      expect(tester.getRect(glass), const Rect.fromLTWH(65, 754, 260, 62));
      final clip = find.ancestor(of: glass, matching: find.byType(ClipRRect));
      expect(tester.getRect(clip.first), tester.getRect(glass));
      for (final label in ['Чаты', 'Вайбы', 'Профиль']) {
        expect(
          find.descendant(of: glass, matching: find.text(label)),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
      await pump(TargetPlatform.android);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('Профиль'), findsOneWidget);
    });
  }
}
