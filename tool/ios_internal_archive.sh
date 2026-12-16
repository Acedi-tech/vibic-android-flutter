#!/bin/bash
# Build locally only. Use ios/TestFlightInternal.plist for internal export.
set -euo pipefail
cd "$(dirname "$0")/.."
number=${1:?Supply a build number}
[[ "$number" =~ ^[1-9][0-9]*$ ]] || exit 2
size="$PWD/build/internal-size/$number"
mkdir -p "$size"
export XCODE_XCCONFIG_FILE="$PWD/ios/Flutter/VibicInternal.xcconfig"
plist=ios/Flutter/GeneratedInternal.plist
plutil -remove UIBackgroundModes -o "$plist" ios/Runner/Info.plist
plutil -insert VibicTestFlightStand -bool true "$plist"
plutil -insert ITSAppUsesNonExemptEncryption -bool false "$plist"
flutter build ipa --release --no-codesign --no-pub -t lib/main.dart \
  --build-name=1.0.1 --build-number="$number" --dart-define=VIBIC_VERSION=1.0.1 \
  --dart-define=VIBIC_INTERNAL_HTTP=true --dart-define=VIBIC_TESTFLIGHT_STAND=true \
  --analyze-size --code-size-directory="$size"
python3 -B tool/check_ios_bundle.py build/ios/archive/Runner.xcarchive --bundle-id com.messeng.vibic --build "$number"
python3 - "$size/snapshot.arm64.json" <<'CHECK'
import pathlib, sys
snapshot = pathlib.Path(sys.argv[1]).read_text()
required = ['VibicApi', 'ChatAttachment', 'ChatPlayback', '176.123.162.135']
review = ['package:cryptography/', 'AesGcm', 'OutboxStore', 'HistoryCache']
if any(x not in snapshot for x in required) or any(x in snapshot for x in review):
    sys.exit("Stop before export. Review the server target and encryption declaration.")
CHECK
