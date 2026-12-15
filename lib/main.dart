import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'history_cache.dart';
import 'keyboard_target.dart';
import 'login.dart';
import 'photo_cache.dart';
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
  runApp(
    VibicApp(
      keyboardTargets: keyboardTargets,
      api: VibicApi(historyCache: HistoryCache(photos: PhotoCache())),
    ),
  );
}

class VibicApp extends StatefulWidget {
  const VibicApp({this.keyboardTargets, this.api, super.key});

  final Stream<int>? keyboardTargets;
  final VibicApi? api;

  @override
  State<VibicApp> createState() => _VibicAppState();
}

class _VibicAppState extends State<VibicApp> {
  static const _storage = FlutterSecureStorage();
  static const _themeKey = 'vibic.appearance';
  ThemeMode _mode = ThemeMode.dark;
  bool _changed = false;
  Future<void> _appearanceWrite = Future.value();

  @override
  void initState() {
    super.initState();
    if (widget.api != null) unawaited(_restoreAppearance());
  }

  Future<void> _restoreAppearance() async {
    try {
      final stored = await _storage.read(key: _themeKey);
      if (mounted && !_changed && stored == ThemeMode.light.name) {
        setState(() => _mode = ThemeMode.light);
      }
    } on PlatformException {
      // The app can still use its default theme.
    }
  }

  void _changeAppearance(ThemeMode mode) {
    setState(() {
      _changed = true;
      _mode = mode;
    });
    // Rapid taps must persist in the same order as the visible selection.
    _appearanceWrite = _appearanceWrite.then((_) async {
      try {
        await _storage.write(key: _themeKey, value: mode.name);
      } on PlatformException {
        // Keep the chosen theme for this app session.
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vibic',
      debugShowCheckedModeBanner: false,
      themeMode: _mode,
      theme: vibicTheme(
        brightness: Brightness.light,
        palette: const VibicPalette.light(),
      ),
      darkTheme: vibicTheme(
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
        return VibicAppearance(
          mode: _mode,
          onChanged: _changeAppearance,
          child: widget.keyboardTargets == null
              ? app
              : StreamBuilder<int>(
                  stream: widget.keyboardTargets,
                  builder: (context, snapshot) =>
                      KeyboardTarget(pixels: snapshot.data, child: app),
                ),
        );
      },
      home: widget.api == null
          ? const LoginScreen()
          : SessionHome(api: widget.api!),
    );
  }
}
