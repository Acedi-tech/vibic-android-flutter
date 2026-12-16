#!/bin/bash
# Local archive only. This script never uploads or requests provisioning.
set -euo pipefail
cd "$(dirname "$0")/.."
number=${1:?Supply a build number}
[[ "$number" =~ ^[1-9][0-9]*$ ]] || exit 2
version=1.0.1
export XCODE_XCCONFIG_FILE="$PWD/ios/Flutter/VibicDemo.xcconfig"
plist=ios/Flutter/GeneratedDemo.plist
/usr/bin/plutil -remove UIBackgroundModes -o "$plist" ios/Runner/Info.plist
/usr/bin/plutil -insert VibicInternalDemo -bool true "$plist"
flutter build ipa --release --no-codesign --no-pub -t lib/preview.dart \
  --build-name="$version" --build-number="$number" \
  --dart-define=VIBIC_VERSION="$version" --dart-define=VIBIC_INTERNAL_DEMO=true
python3 -B tool/check_ios_bundle.py build/ios/archive/Runner.xcarchive \
  --bundle-id com.messeng.vibic --build "$number"
