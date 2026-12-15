import plistlib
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
