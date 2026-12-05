import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'login.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: VibicColors.background,
    ),
  );
  runApp(const VibicApp());
}

class VibicApp extends StatelessWidget {
  const VibicApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vibic',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: VibicColors.background,
        colorScheme: const ColorScheme.dark(primary: VibicColors.accent),
        fontFamily: 'Inter',
      ),
      home: const LoginScreen(),
    );
  }
}
