import base64
import plistlib
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from check_ios_bundle import InvalidBundle, application, check_bundle, check_signing, plist


class IOSBundleTests(unittest.TestCase):
    bundle = "com.example.test"
    team = "TESTTEAM01"

    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.archive = Path(temp.name) / "Test.xcarchive"
        self.app = self.archive / "Products/Applications/Test.app"
        framework = self.app / "Frameworks/App.framework"
        framework.mkdir(parents=True)
        (framework / "App").touch()
        source = Path(__file__).resolve().parents[1] / "ios/Runner/Info.plist"
        self.info = dict(plist(source), CFBundleIdentifier=self.bundle, CFBundleVersion="9",
                         CFBundleShortVersionString="1.0", CFBundleSupportedPlatforms=["iPhoneOS"])
        self.write(self.info)
        self.write(plist(source.with_name("PrivacyInfo.xcprivacy")), "PrivacyInfo.xcprivacy")

    def write(self, data, name="Info.plist"):
        (self.app / name).write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_BINARY))

    def test_archive_and_build(self):
        self.assertEqual(application(self.archive), self.app)
        self.assertFalse(check_bundle(self.app, self.bundle, "9"))
        with self.assertRaises(InvalidBundle):
            check_bundle(self.app, self.bundle, "10")
        with self.assertRaises(InvalidBundle):
            check_bundle(self.app, "com.example.other")

    def test_rejects_simulator_missing_permissions_and_http(self):
        for change in [
            {"CFBundleSupportedPlatforms": ["iPhoneSimulator"]},
            {"NSCameraUsageDescription": " "},
            {"NSAppTransportSecurity": {"NSAllowsArbitraryLoads": True}},
            {"NSAppTransportSecurity": {"NSExceptionDomains": {
                "example.invalid": {"NSExceptionAllowsInsecureHTTPLoads": True}}}},
        ]:
            self.write({**self.info, **change})
            with self.assertRaises(InvalidBundle):
                check_bundle(self.app, self.bundle)

    def test_photo_cache_privacy_is_in_the_application(self):
        name = "PrivacyInfo.xcprivacy"
        entries = plist(self.app / name)["NSPrivacyAccessedAPITypes"]
        (self.app / name).unlink()
        with self.assertRaises(InvalidBundle):
            check_bundle(self.app, self.bundle)
        for category in ("DiskSpace", "FileTimestamp"):
            changed = [dict(entry, NSPrivacyAccessedAPITypeReasons=["unexpected"])
                       if entry["NSPrivacyAccessedAPIType"].endswith(category) else entry
                       for entry in entries]
            self.write({"NSPrivacyAccessedAPITypes": changed}, name)
            with self.assertRaises(InvalidBundle):
                check_bundle(self.app, self.bundle)

    def test_firebase_binding(self):
        config = dict(PROJECT_ID="vibic-c65cd", BUNDLE_ID=self.bundle,
                      GOOGLE_APP_ID="mock", GCM_SENDER_ID="mock")
        name = "GoogleService-Info.plist"
        self.write(config, name)
        self.assertTrue(check_bundle(self.app, self.bundle))
        for change in [dict(PROJECT_ID="other"), dict(BUNDLE_ID="other"), dict(GOOGLE_APP_ID="")]:
            self.write({**config, **change}, name)
            with self.assertRaises(InvalidBundle):
                check_bundle(self.app, self.bundle)

    @unittest.skipUnless(sys.platform == "darwin", "Xcode build phase uses macOS plutil")
    def test_firebase_build_phase(self):
        source = self.archive.parent / "ios"
        (source / "Runner").mkdir(parents=True)
        name = "GoogleService-Info.plist"
        local = source / "Runner" / name
        bundled = self.app / name
        script = Path(__file__).resolve().parents[1] / "ios/prepare_firebase.sh"

        def run(*defines, action="install", target="lib/main.dart", demo=False, stand=False):
            env = dict(SRCROOT=str(source), TARGET_BUILD_DIR=str(self.app.parent),
                       UNLOCALIZED_RESOURCES_FOLDER_PATH=self.app.name,
                       PRODUCT_BUNDLE_IDENTIFIER=self.bundle, PLATFORM_NAME="iphoneos",
                       CONFIGURATION="Release", VIBIC_LOCAL_DEMO="YES" if demo else "NO",
                       ACTION=action, FLUTTER_TARGET=target, PATH="/usr/bin:/bin",
                       DART_DEFINES=",".join(base64.b64encode(v.encode()).decode() for v in defines))
            if stand:
                env.update(VIBIC_TESTFLIGHT_STAND="YES", PRODUCT_BUNDLE_IDENTIFIER="com.messeng.vibic",
                           VIBIC_RUNNER_PLIST="Flutter/GeneratedInternal.plist")
            return subprocess.run(["/bin/sh", str(script)], env=env, capture_output=True).returncode

        endpoint = "VIBIC_API_URL=https://test.invalid/v2"
        self.assertNotEqual(run(endpoint), 0)
        config = dict(PROJECT_ID="vibic-c65cd", BUNDLE_ID=self.bundle,
                      GOOGLE_APP_ID="1:0:ios:test", API_KEY="mock", GCM_SENDER_ID="0")
        for change in [dict(PROJECT_ID="other"), dict(BUNDLE_ID="other"),
                       dict(GOOGLE_APP_ID="1:0:android:test")]:
            local.write_bytes(plistlib.dumps({**config, **change}))
            self.assertNotEqual(run(endpoint), 0)
            self.assertFalse(bundled.exists())
        local.write_bytes(plistlib.dumps(config))
        self.assertNotEqual(run(), 0)
        self.assertNotEqual(run("VIBIC_API_URL=http://test.invalid/v2"), 0)
        self.assertNotEqual(run(endpoint, "VIBIC_INTERNAL_HTTP=true"), 0)
        self.assertNotEqual(run(endpoint, target="lib/preview.dart"), 0)
        self.assertEqual(run("OTHER=test", endpoint), 0)
        self.assertEqual(plist(bundled), config)
        flag = "VIBIC_INTERNAL_DEMO=true"
        preview = dict(target="lib/preview.dart", demo=True)
        self.assertNotEqual(run(flag, demo=True), 0)
        self.assertNotEqual(run(**preview), 0)
        self.assertNotEqual(run(flag, endpoint, **preview), 0)
        self.assertNotEqual(run(flag, "VIBIC_INTERNAL_HTTP=true", **preview), 0)
        self.assertEqual(run(flag, **preview), 0)
        self.assertFalse(bundled.exists())
        flags = ("VIBIC_TESTFLIGHT_STAND=true", "VIBIC_INTERNAL_HTTP=true")
        self.assertNotEqual(run(*flags), 0)
        self.assertNotEqual(run(flags[0], stand=True), 0)
        self.assertNotEqual(run(flags[1], stand=True), 0)
        self.assertNotEqual(run(*flags, flag, stand=True), 0)
        self.assertNotEqual(run(*flags, endpoint, stand=True), 0)
        self.assertNotEqual(run(*flags, stand=True, **preview), 0)
        self.assertEqual(run(*flags, stand=True), 0)
        self.assertFalse(bundled.exists())
        local.unlink()
        self.assertEqual(run(action="build"), 0)
        self.assertFalse(bundled.exists())

    def test_internal_export(self):
        options = plist(Path(__file__).resolve().parents[1] / "ios/TestFlightInternal.plist")
        self.assertIs(options.get("testFlightInternalTestingOnly"), True)
        self.assertIs(options.get("manageAppVersionAndBuildNumber"), False)
        self.assertEqual(options.get("destination"), "export")
        self.assertEqual(options.get("method"), "app-store-connect")

    def test_distribution_entitlements(self):
        entitlements = {
            "com.apple.developer.team-identifier": self.team,
            "application-identifier": "PREFIX." + self.bundle,
            "aps-environment": "production",
        }
        check_signing(entitlements, self.team, self.bundle, True)
        for change in [{"aps-environment": "development"}, {"get-task-allow": True},
                       {"application-identifier": "PREFIX.other"},
                       {"com.apple.developer.team-identifier": "OTHER"}]:
            with self.assertRaises(InvalidBundle):
                check_signing({**entitlements, **change}, self.team, self.bundle, True)


if __name__ == "__main__":
    unittest.main()
