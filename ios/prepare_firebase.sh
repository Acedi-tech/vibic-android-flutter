#!/bin/sh
# Runner build phase. The real Firebase configuration stays outside Git.
set -eu
source_plist="${SRCROOT}/Runner/GoogleService-Info.plist"
resources="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}"
destination="$resources/GoogleService-Info.plist"

fail() {
  echo "error: $1" >&2
  exit 1
}

# The internal demo uses a separate entry point and has no push credentials.
rm -f "$destination"
if [ "${VIBIC_TESTFLIGHT_STAND:-NO}" = YES ]; then
  [ "${VIBIC_LOCAL_DEMO:-NO}" = NO ] &&
    [ "${CONFIGURATION:-}" = Release ] && [ "${PLATFORM_NAME:-}" = iphoneos ] &&
    [ "${PRODUCT_BUNDLE_IDENTIFIER:-}" = com.messeng.vibic ] &&
    [ "${VIBIC_RUNNER_PLIST:-}" = Flutter/GeneratedInternal.plist ] &&
    [ -z "${CODE_SIGN_ENTITLEMENTS:-}" ] || fail "Invalid internal TestFlight settings."
  case "${FLUTTER_TARGET:-}" in
    lib/main.dart|*/lib/main.dart) ;;
    *) fail "Expected the server app." ;;
  esac
  http=false
  internal=false
  for entry in $(printf '%s' "${DART_DEFINES:-}" | tr ',' ' '); do
    define=$(printf '%s' "$entry" | /usr/bin/base64 -D 2>/dev/null) || fail "Invalid build parameter."
    case "$define" in
      VIBIC_INTERNAL_HTTP=true) http=true ;;
      VIBIC_TESTFLIGHT_STAND=true) internal=true ;;
      VIBIC_INTERNAL_DEMO=*|VIBIC_API_URL=*|VIBIC_INTERNAL_HTTP=*|VIBIC_TESTFLIGHT_STAND=*) fail "Conflicting internal flags." ;;
    esac
  done
  $http && $internal || fail "Missing internal test server flags."
  exit 0
fi
if [ "${VIBIC_LOCAL_DEMO:-NO}" = YES ]; then
  case "${FLUTTER_TARGET:-}" in
    lib/preview.dart|*/lib/preview.dart) ;;
    *) fail "Expected the isolated Vibic demo entry point." ;;
  esac
  [ "${CONFIGURATION:-}" = Release ] && [ "${PLATFORM_NAME:-}" = iphoneos ] ||
    fail "The internal demo configuration requires a device Release build."
  [ -z "${CODE_SIGN_ENTITLEMENTS:-}" ] || fail "Unexpected demo entitlements."
  demo=false
  for entry in $(printf '%s' "${DART_DEFINES:-}" | tr ',' ' '); do
    define=$(printf '%s' "$entry" | /usr/bin/base64 -D 2>/dev/null) || fail "Invalid build parameter."
    case "$define" in
      VIBIC_INTERNAL_DEMO=true) demo=true ;;
      VIBIC_INTERNAL_DEMO=*|VIBIC_API_URL=*|VIBIC_INTERNAL_HTTP=*) fail "Conflicting demo flags." ;;
    esac
  done
  $demo || fail "Missing demo flag."
  exit 0
fi

# A local simulator or unsigned compile may run without a server. Do not
# let an offline build become a signed distribution archive.
archive=false
if [ "${ACTION:-}" = install ] && [ "${PLATFORM_NAME:-}" = iphoneos ] &&
   [ "${CODE_SIGNING_ALLOWED:-YES}" != NO ]; then
  archive=true
  case "${FLUTTER_TARGET:-lib/main.dart}" in
    lib/main.dart|*/lib/main.dart) ;;
    *) fail "Only the main Vibic app can be archived." ;;
  esac
fi

if [ ! -f "$source_plist" ]; then
  if $archive; then
    fail "Missing ios/Runner/GoogleService-Info.plist for the signed Vibic archive."
  fi
  echo "Vibic: no local Firebase plist. Push is unavailable."
  exit 0
fi

value() {
  /usr/bin/plutil -extract "$1" raw -o - "$source_plist" 2>/dev/null || return 1
}
[ "$(value PROJECT_ID)" = vibic-c65cd ] || fail "Unexpected Firebase project."
[ "$(value BUNDLE_ID)" = "${PRODUCT_BUNDLE_IDENTIFIER:?}" ] || fail "Firebase Bundle ID differs from Runner."
case "$(value GOOGLE_APP_ID)" in
  1:*:ios:?*) ;;
  *) fail "Missing or invalid Firebase iOS app ID." ;;
esac
[ -n "$(value API_KEY)" ] && [ -n "$(value GCM_SENDER_ID)" ] || fail "Incomplete Firebase plist."

if $archive; then
  # Flutter encodes each dart-define separately. Never print the values.
  endpoint=''
  for entry in $(printf '%s' "${DART_DEFINES:-}" | tr ',' ' '); do
    define=$(printf '%s' "$entry" | /usr/bin/base64 -D 2>/dev/null) || fail "Invalid Flutter build parameter."
    case "$define" in
      VIBIC_API_URL=*) endpoint=${define#VIBIC_API_URL=} ;;
      VIBIC_INTERNAL_HTTP=true|VIBIC_TESTFLIGHT_STAND=*) fail "Internal HTTP is unsupported for public release." ;;
    esac
  done
  printf '%s\n' "$endpoint" | LC_ALL=C grep -Eq '^https://[a-zA-Z0-9.-]+(:[0-9]{1,5})?/v2/?$' ||
    fail "Set the approved HTTPS VIBIC_API_URL ending in /v2 before archiving."
fi
mkdir -p "$resources"
/usr/bin/install -m 0644 "$source_plist" "$destination"
