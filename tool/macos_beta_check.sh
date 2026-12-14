#!/bin/bash
# Run inside a local test checkout. Do not capture environment dumps, secrets or device identifiers.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "$(uname -s)" != Darwin ]; then
  echo "Requires macOS and Xcode." >&2
  exit 2
fi
mode="${1:-check}"
case "$mode" in check|simulator|unsigned) ;; *) echo "Usage: bash tool/macos_beta_check.sh [check|simulator|unsigned]"; exit 2 ;; esac
report="$(mktemp -t vibic-beta)"
echo "Shareable checklist (review before sharing): $report"
record() { printf '%s\n' "$*" | tee -a "$report"; }
trap 'r=$?; printf "Exit code %s\n" "$r" >> "$report"; echo "Checklist: $report"' EXIT
export FLUTTER_SUPPRESS_ANALYTICS=true
record "Vibic · $(date -u +%Y-%m-%dT%H:%MZ) · $mode"
record "macOS $(sw_vers -productVersion), $(uname -m)"
for cmd in git xcodebuild xcrun flutter pod maestro codex; do
  if command -v "$cmd" >/dev/null 2>&1; then record "$cmd: found"; else record "$cmd: missing from PATH"; fi
done
if [ -d /Applications/Codex.app ]; then record "Codex.app: installed"; fi
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  record "Git $(git branch --show-current) $(git rev-parse --short HEAD)"
  record "Local entries: $(git status --porcelain | wc -l | tr -d ' ')"
fi
if command -v xcodebuild >/dev/null && xcodebuild -version >/dev/null 2>&1; then
  xcodebuild -version | tee -a "$report"
  record "iOS SDK $(xcrun --sdk iphoneos --show-sdk-version)"
  xcrun simctl list runtimes 2>/dev/null | grep '^iOS' | cut -d'(' -f1 | tee -a "$report" || true
  record "Installed iPhone simulators: $(xcrun simctl list devices available | awk '/iPhone/{i++} END{print i+0}')"
  record "Local signing identities: $(security find-identity -v -p codesigning | awk '/valid identities found/{print $1}')"
else
  record "Xcode not ready. Check active developer directory and initial Xcode setup."
fi
if [ -f ios/Runner/GoogleService-Info.plist ]; then record "Firebase plist present"; else record "Firebase plist absent"; fi
if grep -q 'aps-environment' ios/Runner/Runner.entitlements; then record "aps-environment present"; else record "aps-environment absent"; fi
if ! command -v flutter >/dev/null 2>&1; then record "Flutter SDK required, Windows baseline 3.50.1"; exit 3; fi
flutter --version | sed -n '1p' | tee -a "$report"
# The verbose diagnostics remain local. They may contain host paths and device identifiers.
flutter doctor -v || record "Doctor returned warnings or errors"
flutter devices
if [ "$mode" = check ]; then record "Inventory complete. No build attempted."; exit 0; fi
record "Resolving locked dependencies"
flutter pub get --enforce-lockfile
record "Dependencies resolved. Building $mode"
endpoint=()
if [ -n "${VIBIC_API_URL:-}" ]; then
  if [[ ! "$VIBIC_API_URL" =~ ^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?/v2/?$ ]]; then
    record "Expected an HTTPS v2 endpoint without credentials or parameters."
    exit 2
  fi
  endpoint=("--dart-define=VIBIC_API_URL=$VIBIC_API_URL")
  record "HTTPS configuration provided. Live testing requires an approved account."
else
  record "Offline build. Inspect the signed-out UI only."
fi
if [ "$mode" = unsigned ]; then
  flutter build ios --release --no-codesign --no-pub ${endpoint[@]+"${endpoint[@]}"}
  record "Physical-device compilation passed without signing. No installation or upload."
  exit 0
fi
flutter build ios --simulator --debug --no-pub ${endpoint[@]+"${endpoint[@]}"}
record "Simulator compilation passed"
booted="$(xcrun simctl list devices booted | awk '/iPhone.*\(Booted\)/ {print $(NF-1)}' | tr -d '()')"
if [ "$(printf '%s\n' "$booted" | grep -c '^[0-9A-Fa-f-]\{36\}$' || true)" != 1 ]; then
  record "Start exactly one test iPhone simulator in Xcode and run simulator mode again. Launch pending."
  exit 4
fi
app=build/ios/iphonesimulator/Runner.app
id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")"
xcrun simctl install "$booted" "$app"
launch="$(xcrun simctl launch "$booted" "$id")"
pid="${launch##* }"
sleep 5
if ! [[ "$pid" =~ ^[0-9]+$ ]] || ! kill -0 "$pid" 2>/dev/null; then
  record "Simulator process did not stay alive for five seconds. Check local crash reports."
  exit 5
fi
record "Simulator launched $id. Manually verify the login screen."
if command -v maestro >/dev/null 2>&1 && [ "${VIBIC_SIGNED_OUT_TEST:-0}" = 1 ]; then
  maestro --device "$booted" test -e APP_ID="$id" .maestro/login_validation.yaml
  record "Maestro signed-out validation passed"
else
  record "Maestro not run. Requires a signed-out test simulator and VIBIC_SIGNED_OUT_TEST=1."
fi
