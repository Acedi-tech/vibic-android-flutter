import 'package:flutter/foundation.dart';

// The network entry point never sets a preview home or a demo login handler.
const localDemoEnabled =
    kDebugMode ||
    (kReleaseMode &&
        bool.fromEnvironment('VIBIC_INTERNAL_DEMO') &&
        !bool.hasEnvironment('VIBIC_API_URL') &&
        !bool.hasEnvironment('VIBIC_INTERNAL_HTTP'));
