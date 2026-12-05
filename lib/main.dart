import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'login.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
        final overlay = Theme.of(context).brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark;

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlay.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: VibicPalette.of(
              context,
            )[VibicColor.background],
          ),
          child: child!,
        );
      },
      home: const LoginScreen(),
    );
  }
}
