import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'keyboard_target.dart';
import 'login.dart';
import 'session_home.dart';
import 'theme.dart';
import 'vibic_api.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Stream<int>? keyboardTargets;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    keyboardTargets = const EventChannel('vibic/keyboard_target')
        .receiveBroadcastStream()
        .cast<int>();
  }
  runApp(VibicApp(keyboardTargets: keyboardTargets, api: VibicApi()));
}

class VibicApp extends StatelessWidget {
  const VibicApp({this.keyboardTargets, this.api, super.key});

  final Stream<int>? keyboardTargets;
  final VibicApi? api;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vibic',
      debugShowCheckedModeBanner: false,
      theme: vibicTheme(
        brightness: Brightness.dark,
        palette: const VibicPalette.dark(),
      ),
      builder: (context, child) {
        final theme = Theme.of(context);
        final overlay = theme.brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark;

        final app = AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlay.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarDividerColor: Colors.transparent,
            systemNavigationBarContrastEnforced: false,
          ),
          child: ColoredBox(
            color: theme.scaffoldBackgroundColor,
            child: child!,
          ),
        );
        if (keyboardTargets == null) return app;
        return StreamBuilder<int>(
          stream: keyboardTargets,
          builder: (context, snapshot) =>
              KeyboardTarget(pixels: snapshot.data, child: app),
        );
      },
      home: api == null ? const LoginScreen() : SessionHome(api: api!),
    );
  }
}
