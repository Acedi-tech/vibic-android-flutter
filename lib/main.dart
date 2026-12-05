import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'login.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  runApp(const VibicApp());
}

class VibicApp extends StatelessWidget {
  const VibicApp({super.key});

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

        return AnnotatedRegion<SystemUiOverlayStyle>(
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
      },
      home: const LoginScreen(),
    );
  }
}
