#!/usr/bin/env python3
"""Exercise build-android.sh against fake SDK executables, never real devices."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class AndroidBuildPolicyTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / "tools").mkdir()
        (self.root / "android").mkdir()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.trace = self.root / "trace"
        self.script = self.root / "tools/build-android.sh"
        shutil.copyfile(ROOT / "tools/build-android.sh", self.script)
        self.env = os.environ.copy()
        self.env.pop("ANDROID_SERIAL", None)
        self.env.update({
            "PATH": str(self.bin) + os.pathsep + self.env.get("PATH", ""),
            "TRACE": str(self.trace),
            "FAKE_DEVICES": "one\tdevice\ntwo\tdevice",
        })
        self.fake("flutter", '''
echo "flutter $*" >> "$TRACE"
if [[ "$1 $2" == "build apk" ]]; then
  mkdir -p build/app/outputs/flutter-apk
  printf 'fake apk' > build/app/outputs/flutter-apk/app-debug.apk
fi
''')
        self.fake("dart", 'echo "dart $*" >> "$TRACE"')
        self.fake("java", 'echo "java $*" >> "$TRACE"')
        self.fake("apksigner", "printf 'Signer #1 certificate SHA-256 digest: aabbcc\\n'")
        self.fake("adb", '''
echo "adb $*" >> "$TRACE"
if [[ "$1" == "devices" ]]; then
  printf 'List of devices attached\\n%b\\n' "$FAKE_DEVICES"
elif [[ "$3" == "install" ]]; then
  echo Success
fi
''')

    def fake(self, name, body):
        path = self.bin / name
        path.write_text("#!/usr/bin/env bash\nset -e\n" + body + "\n")
        path.chmod(0o755)

    def run_install(self, serial=None, devices=None):
        env = self.env.copy()
        if serial is not None:
            env["ANDROID_SERIAL"] = serial
        if devices is not None:
            env["FAKE_DEVICES"] = devices
        result = subprocess.run(
            ["bash", str(self.script), "debug", "--install"],
            env=env, text=True, capture_output=True, timeout=20
        )
        return result, self.trace.read_text()

    def test_ambiguous_target_fails_before_build(self):
        result, trace = self.run_install()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Multiple authorized devices", result.stderr)
        self.assertNotIn("flutter build", trace)
        self.assertNotIn("install -r", trace)

    def test_explicit_authorized_device_and_locked_build(self):
        result, trace = self.run_install(serial="two")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("flutter pub get --enforce-lockfile", trace)
        self.assertIn("flutter build apk --no-pub --debug", trace)
        self.assertIn("adb -s two install -r", trace)
        self.assertNotIn("adb -s one", trace)

    def test_single_authorized_device(self):
        result, trace = self.run_install(devices="one\tunauthorized\ntwo\tdevice")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("adb -s two install -r", trace)

    def test_disconnected_or_unauthorized_selection_fails(self):
        result, trace = self.run_install(serial="missing")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("ANDROID_SERIAL", result.stderr)
        self.assertNotIn("flutter build", trace)


if __name__ == "__main__":
    unittest.main(verbosity=2)
