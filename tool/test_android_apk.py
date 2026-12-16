"""Negative checks for tool/android_apk.py. No keystore or Android SDK needed."""
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path
from zipfile import ZipFile

import android_apk as apk


class AndroidChecks(unittest.TestCase):
    def test_preview_flag_is_opt_in_and_internal(self):
        for mode in ("internal", "https", "offline"):
            for preview in (True, False):
                with self.subTest(mode=mode, preview=preview), patch.object(apk, "run") as run:
                    apk.build(mode, 28, preview)
                    self.assertEqual("--dart-define=VIBIC_CHAT_HEADER_06=true" in run.call_args.args,
                                     preview and mode == "internal")

    def test_package_version_and_abi(self):
        report = (f"package: name='{apk.PACKAGE}' versionCode='19' versionName='0.1.0'\n"
                  "native-code: 'arm64-v8a'\n")
        apk.identity(report, 19)
        with self.assertRaises(ValueError):
            apk.identity(report + "application-debuggable", 19)
        for old, new in [(apk.PACKAGE, "other"), ("19", "18"), ("0.1.0", "0.2.0"),
                         ("'arm64-v8a'", "'arm64-v8a' 'x86_64'")]:
            with self.subTest(new=new), self.assertRaises(ValueError):
                apk.identity(report.replace(old, new), 19)

    def test_both_schemes_and_single_signer(self):
        report = ("Verified using v2 scheme (APK Signature Scheme v2): true\n"
                  "Verified using v3 scheme (APK Signature Scheme v3): true\n"
                  "Signer #1 certificate DN: CN=Android Debug\n"
                  f"Signer #1 certificate SHA-256 digest: {'a' * 64}\n")
        self.assertEqual(apk.certificate(report), "a" * 64)
        for bad in [report.replace("v2", "v1"), report.replace("v3", "v3.1"),
                    report.replace("true", "false"), report + report]:
            with self.assertRaises(ValueError):
                apk.certificate(bad)

    def test_only_the_exact_internal_exception(self):
        main = """E: network-security-config (line=2)
                    E: base-config (line=3)
                      A: cleartextTrafficPermitted=false"""
        internal = main + f"""
                    E: domain-config (line=4)
                      A: cleartextTrafficPermitted=true
                      E: domain (line=5)
                        A: includeSubdomains=false
                        T: '{apk.STAND}'"""
        apk.check_policy(main, False)
        apk.check_policy(internal, True)
        with self.assertRaises(ValueError):
            apk.check_policy(internal, False)
        for bad in [main, internal.replace("false", "true"), internal.replace(apk.STAND, "other"),
                    internal + "\nE: domain", internal.replace("includeSubdomains=false",
                                                              "includeSubdomains=true")]:
            with self.assertRaises(ValueError):
                apk.check_policy(bad, True)

    def test_ip_leak_outside_dart_code(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "check.apk"
            with ZipFile(path, "w") as archive:
                archive.writestr("lib/arm64-v8a/libapp.so", apk.PROBE)
                archive.writestr("lib/arm64-v8a/libflutter.so", b"")
            apk.check_payload(path, "https")
            with self.assertRaises(ValueError):
                apk.check_payload(path, "internal")
            with ZipFile(path, "a") as archive:
                archive.writestr("resources.arsc", apk.STAND.encode("utf-16le"))
            with self.assertRaises(ValueError):
                apk.check_payload(path, "https")


if __name__ == "__main__":
    unittest.main()
