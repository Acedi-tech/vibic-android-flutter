"""Build and verify local Android Debug-signed Vibic APKs. Never installs or sends."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = "com.vibic.vibic_flutter_preview"
VERSION = "0.1.0"
BASE_SHA = "7b01edceed29743c5271f233cda5146be179eaa0d1785abd789800da9aa990f6"
STAND = "176.123.162.135"
# Synthetic address for a transport check, never a default application endpoint.
PROBE = "https://vibic.invalid/v2"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def run(*args, stdin=None, live=False):
    result = subprocess.run(args, cwd=ROOT, input=stdin, text=True,
                            encoding="utf-8", errors="replace", capture_output=not live)
    # Do not echo signing inputs, resource tables or Firebase configuration.
    require(result.returncode == 0, f"{Path(args[0]).name} failed ({result.returncode})")
    return result.stdout


def identity(badging, code):
    expected = f"package: name='{PACKAGE}' versionCode='{code}' versionName='{VERSION}'"
    require(badging.startswith(expected), "Unexpected Android package or version")
    require("application-debuggable" not in badging, "Debuggable APK is not a release")
    if code != 18:
        require(re.search(r"^native-code: 'arm64-v8a'\s*$", badging, re.M),
                "Expected only arm64-v8a")


def certificate(report):
    for version in (2, 3):
        require(re.search(rf"^Verified using v{version} scheme .*: true$", report, re.M),
                f"Missing verified signature v{version}")
    matches = re.findall(r"^Signer #\d+ certificate SHA-256 digest: ([0-9a-f]{64})$",
                         report, re.M)
    require(len(matches) == 1 and "CN=Android Debug" in report,
            "Expected a single Android Debug signer")
    return matches[0]


def check_policy(xml, internal):
    nodes = [re.sub(r" \(line=\d+\)$", "", line.strip())
             for line in xml.splitlines() if line.strip()]
    expected = ["E: network-security-config", "E: base-config",
                "A: cleartextTrafficPermitted=false"]
    if internal:
        expected.extend(["E: domain-config", "A: cleartextTrafficPermitted=true",
                         "E: domain", "A: includeSubdomains=false", f"T: '{STAND}'"])
    require(nodes == expected, "Unexpected compiled cleartext policy")


def check_payload(apk, mode):
    with zipfile.ZipFile(apk) as archive:
        require(archive.testzip() is None, "ZIP integrity check failed")
        names = archive.namelist()
        require(len(names) == len(set(names)), "Duplicate ZIP entries")
        native_libs = [n for n in names if n.startswith("lib/") and n.endswith(".so")]
        require(all(n.startswith("lib/arm64-v8a/") for n in native_libs),
                "Unexpected native library ABI")
        require("lib/arm64-v8a/libflutter.so" in names, "Missing Flutter runtime")
        app = archive.read("lib/arm64-v8a/libapp.so")
        if mode == "internal":
            require(f"http://{STAND}:8080/v2".encode() in app, "Missing test endpoint")
        else:
            for name in names:
                data = archive.read(name)
                require(STAND.encode() not in data and STAND.encode("utf-16le") not in data,
                        "Test IP in protected APK")
        require((PROBE.encode() in app) == (mode == "https"), "Unexpected HTTPS probe state")


class AndroidTools:
    def __init__(self):
        sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
        require(sdk and os.environ.get("JAVA_HOME"), "Set ANDROID_HOME and JAVA_HOME")
        self.tools = Path(sdk) / "build-tools" / "36.0.0"
        self.java = Path(os.environ["JAVA_HOME"]) / "bin/java.exe"
        self.signer = self.tools / "lib/apksigner.jar"

    def aapt(self, *args):
        return run(self.tools / "aapt2.exe", "dump", *args)

    def audit(self, apk, code):
        identity(run(self.tools / "aapt.exe", "dump", "badging", apk), code)
        run(self.tools / "zipalign.exe", "-c", "-P", "16", "4", apk)
        return certificate(run(self.java, "-jar", self.signer, "verify", "--verbose",
                               "--print-certs", apk))

    def resources(self, apk, mode):
        manifest = self.aapt("xmltree", apk, "--file", "AndroidManifest.xml")
        resources = self.aapt("resources", apk)
        config = re.search(r"networkSecurityConfig\(\w+\)=@(0x\w+)", manifest)
        require(config, "No network security policy in manifest")
        paths = re.findall(rf"resource {config[1]} xml/network_security_config\s+"
                           r"\(\) \(file\) (\S+) type=XML", resources)
        require(len(paths) == 1, "Missing network policy resource")
        check_policy(self.aapt("xmltree", apk, "--file", paths[0]), mode == "internal")
        for name in ("firebase_messaging_auto_init_enabled", "firebase_analytics_collection_enabled"):
            require(re.search(rf'android:name\(\w+\)="{name}".*\n\s+A: .*:value\(\w+\)=false',
                              manifest), f"Expected disabled {name}")
        firebase = "string/google_app_id" in resources
        if firebase:
            require(mode == "https" and re.search(
                r'string/project_id\s+\(\) "vibic-c65cd"', resources),
                "Unexpected Firebase client in APK")
        return firebase

    def sign(self, source, target, key):
        # Public Android SDK debug default only. No release key or password argument.
        run(self.java, "-jar", self.signer, "sign", "--ks", key, "--ks-key-alias",
            "androiddebugkey", "--ks-pass", "stdin", "--v2-signing-enabled", "true",
            "--v3-signing-enabled", "true", "--v4-signing-enabled", "false",
            "--out", target, source, stdin="android\n")


def build(mode, code, header06=False):
    flags = {"internal": ["--dart-define=VIBIC_INTERNAL_HTTP=true"],
             "https": [f"--dart-define=VIBIC_API_URL={PROBE}"], "offline": []}
    if header06:
        flags["internal"].append("--dart-define=VIBIC_CHAT_HEADER_06=true")
    run("flutter.bat", "build", "apk", "--no-pub", "--release",
        "--target-platform=android-arm64", f"--build-name={VERSION}",
        f"--build-number={code}", *flags[mode], live=True)
    return ROOT / "build/app/outputs/flutter-apk/app-release.apk"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--v18", type=Path, required=True)
    parser.add_argument("--mode", choices=("offline", "https", "internal"), default="offline")
    parser.add_argument("--code", type=int, default=19)
    parser.add_argument("--verify", type=Path, help="Only re-check an existing signed APK")
    parser.add_argument("--out-dir", type=Path, default=ROOT / "android/.local-apks")
    parser.add_argument("--header06", action="store_true", help="Preview Mobile 03 chat header in internal APK")
    args = parser.parse_args()
    require(not args.header06 or args.mode == "internal", "Header preview requires internal mode")
    require(18 < args.code <= 2100000000, "versionCode must increase from v18")
    require(digest(args.v18) == BASE_SHA, "Expected the recorded Vibic v18 APK")
    tools = AndroidTools()
    previous = tools.audit(args.v18.resolve(), 18)

    def verify(apk):
        require(tools.audit(apk, args.code) == previous, "Signer differs from v18")
        check_payload(apk, args.mode)
        firebase = tools.resources(apk, args.mode)
        print(f"{PACKAGE} {VERSION}+{args.code} arm64-v8a {args.mode} Firebase={firebase}")
        print(f"Android Debug v2/v3 matches v18: {previous}")
        print("ZIP, zipalign -P 16, manifest, network policy and Dart endpoint OK")
        return digest(apk)

    if args.verify:
        target = args.verify.resolve()
        sha = verify(target)
    else:
        target = args.out_dir.resolve() / f"Vibic-{args.mode}-arm64-v{args.code}.apk"
        require(not target.exists(), f"Refusing to replace {target}")
        key = Path.home() / ".android/debug.keystore"
        require(key.is_file(), "Missing existing debug keystore; do not generate a new key")
        source = build(args.mode, args.code, args.header06)
        target.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=target.parent) as temp:
            staged = Path(temp) / "signed.apk"
            tools.sign(source, staged, key)
            sha = verify(staged)
            # NTFS hard link publishes the verified bytes atomically without replacement.
            os.link(staged, target)
        require(digest(target) == sha, "Final checksum mismatch")
    print(f"{target} ({target.stat().st_size} bytes)\nSHA-256 {sha}")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, zipfile.BadZipFile, KeyError) as error:
        sys.exit(f"Android check failed: {error}")
