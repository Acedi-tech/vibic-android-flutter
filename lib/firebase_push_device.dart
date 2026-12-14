import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'push_session.dart';
import 'vibic_api.dart';

class FirebasePushDevice implements PushDevice {
  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  @override
  Future<bool> initialize() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS))
      return false;
    if (defaultTargetPlatform == TargetPlatform.android &&
        await const MethodChannel('vibic/push')
                .invokeMethod<bool>('hasGoogleServices') !=
            true) {
      return false;
    }
    final app = await Firebase.initializeApp();
    if (app.options.projectId != 'vibic-c65cd') return false;
    return _messaging.isSupported();
  }

  @override
  Future<bool> hasPermission({required bool prompt}) async {
    var settings = await _messaging.getNotificationSettings();
    if (prompt &&
        (settings.authorizationStatus == AuthorizationStatus.notDetermined ||
            (defaultTargetPlatform == TargetPlatform.android &&
                settings.authorizationStatus == AuthorizationStatus.denied))) {
      settings = await _messaging.requestPermission();
    }
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> token() async {
    if (defaultTargetPlatform == TargetPlatform.iOS &&
        await _messaging.getAPNSToken() == null)
      return null;
    // Server 3394929 uses message.token. Do not silently replace its
    // registration token with a Firebase installation ID (onRegistered).
    // ignore: deprecated_member_use
    return _messaging.getToken().timeout(const Duration(seconds: 15));
  }

  @override
  // Keep the token and its rotation stream on the same protocol.
  // ignore: deprecated_member_use
  Stream<String> get rotations => _messaging.onTokenRefresh;
  @override
  Stream<VibicJson> get foreground =>
      FirebaseMessaging.onMessage.map((message) => message.data);
  @override
  Stream<VibicJson> get opened =>
      FirebaseMessaging.onMessageOpenedApp.map((message) => message.data);
  @override
  Future<VibicJson?> initialMessage() async =>
      (await _messaging.getInitialMessage())?.data;
}
