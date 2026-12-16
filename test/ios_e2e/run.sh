#!/bin/bash
# Run in a throwaway iPhone simulator. No real accounts or server requests.
set -euo pipefail
cd "$(dirname "$0")/../.."
device_type=${1:-com.apple.CoreSimulator.SimDeviceType.iPhone-17e}
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys
available=[r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"] and any(d["identifier"] == sys.argv[1] for d in r["supportedDeviceTypes"])]
print(max(available,key=lambda r:tuple(map(int,r["version"].split("."))))["identifier"])' "$device_type")
sim=$(xcrun simctl create "Vibic E2E $$" "$device_type" "$runtime")
cleanup() {
  xcrun simctl shutdown "$sim" >/dev/null 2>&1 || true
  xcrun simctl delete "$sim"
}
trap cleanup EXIT
xcrun simctl boot "$sim"
mkdir -p build
out=$(mktemp -d "$PWD/build/e2e.XXXXXX")
flutter build ios --debug --simulator --no-pub --dart-define=VIBIC_SIMULATOR_TEST=true -t test/ios_e2e/fixture.dart
xcrun simctl bootstatus "$sim" -b
xcrun simctl install "$sim" build/ios/iphonesimulator/Runner.app
xcrun simctl launch "$sim" com.vibic.vibicFlutterPreview
xcodebuild -project test/ios_e2e/Smoke.xcodeproj -scheme Smoke \
  -destination "platform=iOS Simulator,id=$sim" -derivedDataPath "$out/DerivedData" \
  -parallel-testing-enabled NO -resultBundlePath "$out/Smoke.xcresult" test
