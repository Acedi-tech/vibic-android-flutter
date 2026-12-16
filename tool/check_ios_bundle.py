#!/usr/bin/env python3
"""Check an iOS .app or .xcarchive locally. Never upload files or print keys."""
import argparse
import plistlib
import subprocess
import sys
from pathlib import Path


class InvalidBundle(Exception):
    pass


def require(ok, message):
    if not ok:
        raise InvalidBundle(message)


def plist(file):
    with file.open("rb") as stream:
        return plistlib.load(stream)


def application(path):
    if path.suffix == ".xcarchive":
        apps = list((path / "Products/Applications").glob("*.app"))
        require(len(apps) == 1, "Expected a single archived application.")
        return apps[0]
    require(path.suffix == ".app" and path.is_dir(), "Expected an .app or .xcarchive.")
    return path


def check_photo_cache_privacy(app):
    path = app / "PrivacyInfo.xcprivacy"
    require(path.is_file(), "Missing Runner privacy manifest.")
    manifest = plist(path)
    require(isinstance(manifest, dict), "Invalid Runner privacy manifest.")
    entries = manifest.get("NSPrivacyAccessedAPITypes")
    require(isinstance(entries, list), "Missing accessed API declarations.")
    for api, reason in (("DiskSpace", "E174.1"), ("FileTimestamp", "C617.1")):
        matches = [entry.get("NSPrivacyAccessedAPITypeReasons") for entry in entries
                   if isinstance(entry, dict) and entry.get("NSPrivacyAccessedAPIType") ==
                   "NSPrivacyAccessedAPICategory" + api]
        require(any(isinstance(values, list) and reason in values for values in matches),
                "Missing photo cache privacy reason for " + api)


def check_bundle(app, bundle_id, build=None):
    info = plist(app / "Info.plist")
    require(info.get("CFBundleIdentifier") == bundle_id, "Unexpected Bundle ID.")
    require(info.get("CFBundlePackageType") == "APPL", "Expected an iOS app.")
    require(info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"], "Expected a device build.")
    require(info.get("CFBundleShortVersionString"), "Missing version name.")
    number = info.get("CFBundleVersion")
    require(number and (build is None or number == build), "Missing or unexpected build number.")
    for permission in ("Camera", "Microphone", "PhotoLibrary", "PhotoLibraryAdd", "Contacts"):
        key = "NS" + permission + "UsageDescription"
        text = info.get(key)
        require(isinstance(text, str) and text.strip(), "Missing usage description for " + permission)
    ats = info.get("NSAppTransportSecurity", {})
    require(not any(ats.get(key) for key in ("NSAllowsArbitraryLoads",
            "NSAllowsArbitraryLoadsInWebContent", "NSAllowsArbitraryLoadsForMedia")),
            "Unexpected transport exception in the app.")
    for settings in ats.get("NSExceptionDomains", {}).values():
        require(not settings.get("NSExceptionAllowsInsecureHTTPLoads"), "Unexpected HTTP exception.")
    require((app / "Frameworks/App.framework/App").is_file(), "Flutter application binary missing.")
    check_photo_cache_privacy(app)
    firebase = app / "GoogleService-Info.plist"
    if firebase.exists():
        config = plist(firebase)
        require(config.get("BUNDLE_ID") == bundle_id, "Firebase Bundle ID mismatch.")
        require(config.get("PROJECT_ID") == "vibic-c65cd", "Unexpected Firebase project.")
        require(config.get("GOOGLE_APP_ID") and config.get("GCM_SENDER_ID"), "Incomplete Firebase plist.")
    return firebase.exists()


def check_signing(entitlements, team, bundle_id, require_push):
    require(entitlements.get("com.apple.developer.team-identifier") == team, "Signing team mismatch.")
    app_id = entitlements.get("application-identifier", "")
    prefix, _, identifier = app_id.partition(".")
    require(prefix and identifier == bundle_id, "Signed application identifier mismatch.")
    require(not entitlements.get("get-task-allow"), "Development signature detected.")
    if require_push:
        require(entitlements.get("aps-environment") == "production",
                "Production APNs entitlement missing from distribution build.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", type=Path)
    parser.add_argument("--bundle-id", required=True, help="Expected Bundle ID from Apple")
    parser.add_argument("--build", help="Expected CFBundleVersion")
    parser.add_argument("--distribution-team", help="Verify a distribution-signed application on macOS")
    parser.add_argument("--require-push", action="store_true", help="Require bundled Firebase and production APNs")
    args = parser.parse_args()
    if args.require_push and not args.distribution_team:
        parser.error("--require-push requires --distribution-team")
    try:
        app = application(args.path.resolve())
        firebase = check_bundle(app, args.bundle_id, args.build)
        if args.require_push:
            require(firebase, "No Firebase plist in the app bundle.")
        if args.distribution_team:
            subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)],
                           capture_output=True, check=True)
            result = subprocess.run(["/usr/bin/codesign", "-d", "--xml", "--entitlements", "-", str(app)],
                                    capture_output=True, check=True)
            check_signing(plistlib.loads(result.stdout), args.distribution_team, args.bundle_id,
                          args.require_push)
            print("Signature and requested entitlements checked.")
        else:
            print("Device bundle checked. Signature not checked.")
        print("Firebase plist present." if firebase else "Firebase plist absent. Push not verified.")
        print("No upload performed. Network login and TestFlight availability require separate checks.")
    except InvalidBundle as exc:
        print(exc, file=sys.stderr)
        return 1
    except (OSError, ValueError, TypeError, AttributeError, plistlib.InvalidFileException,
            subprocess.CalledProcessError):
        print("Could not verify the app, property lists or signature.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
