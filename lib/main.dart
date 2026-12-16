import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_mode.dart';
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
      api: VibicApi(
        historyCache:
            const bool.fromEnvironment('VIBIC_TESTFLIGHT_STAND') ||
                (defaultTargetPlatform == TargetPlatform.iOS &&
                    const bool.fromEnvironment('VIBIC_INTERNAL_HTTP'))
            ? null
            : HistoryCache(photos: PhotoCache()),
      ),
    ),
  );
}

class VibicApp extends StatefulWidget {
  const VibicApp({this.keyboardTargets, this.api, super.key}) : _preview = null;

  const VibicApp.preview(Widget home, {super.key})
    : assert(localDemoEnabled),
      _preview = home,
      api = null,
      keyboardTargets = null;

  final Widget? _preview;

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
    if (widget.api != null || widget._preview != null)
      unawaited(_restoreAppearance());
  }

  Future<void> _restoreAppearance() async {
    try {
      final stored = await _storage.read(key: _themeKey);
      final saved = ThemeMode.values
          .where((mode) => mode.name == stored)
          .firstOrNull;
      if (mounted && !_changed && saved != null) {
        setState(() => _mode = saved);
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
            child: theme.platform == TargetPlatform.iOS
                ? _KeyboardDismissal(child: child!)
                : child!,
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
      home: localDemoEnabled && widget._preview != null
          ? widget._preview
          : widget.api == null
          ? const LoginScreen()
          : SessionHome(api: widget.api!),
    );
  }
}

// The nested field/button wins a tap. Observe vertical travel without
// competing with scrolling, text selection or the tab bar for the gesture.
class _KeyboardDismissal extends StatefulWidget {
  const _KeyboardDismissal({required this.child});
  final Widget child;

  @override
  State<_KeyboardDismissal> createState() => _KeyboardDismissalState();
}

class _KeyboardDismissalState extends State<_KeyboardDismissal> {
  int? _pointer;
  Offset _origin = Offset.zero;
  FocusNode? _field;

  void _dismiss() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus?.context?.findAncestorWidgetOfExactType<EditableText>() != null ||
        focus?.context?.widget is EditableText ||
        MediaQuery.viewInsetsOf(context).bottom > 0) {
      focus?.unfocus();
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (e) {
      _pointer = e.pointer;
      _origin = e.position;
      _field = FocusManager.instance.primaryFocus;
    },
    onPointerMove: (e) {
      if (e.pointer != _pointer || _field != FocusManager.instance.primaryFocus)
        return;
      final delta = e.position - _origin;
      if (delta.dy.abs() > 16 && delta.dy.abs() > delta.dx.abs()) {
        _pointer = null;
        _dismiss();
      }
    },
    onPointerCancel: (_) => _pointer = null,
    onPointerUp: (_) => _pointer = null,
    child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      onTap: _dismiss,
      child: widget.child,
    ),
  );
}
