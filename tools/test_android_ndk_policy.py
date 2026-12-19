#!/usr/bin/env python3
"""Verify bounded SDK retries without downloading or modifying a real SDK."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
REVISION = "28.2.13676358"


class NdkRetryTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.ndk = self.root / "ndk" / REVISION
        self.count = self.root / "attempts"
        self.manager = self.root / "cmdline-tools/latest/bin/sdkmanager"
        self.manager.parent.mkdir(parents=True)
        self.manager.write_text("""#!/usr/bin/env bash
set -eu
count=0
if [[ -f "$COUNT" ]]; then count=$(cat "$COUNT"); fi
count=$((count+1))
echo "$count" > "$COUNT"
[[ "$*" == *"ndk;28.2.13676358"* ]] || exit 42
if [[ "$count" -le "$FAILURES" ]]; then exit 1; fi
mkdir -p "$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
printf 'Pkg.Revision = 28.2.13676358\\n' > "$NDK/source.properties"
if [[ "$INCOMPLETE" == 0 ]]; then
  touch "$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/clang"
  chmod +x "$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/clang"
fi
""")
        self.manager.chmod(0o755)

    def run_check(self, failures=0, incomplete=0):
        env = os.environ.copy()
        env.update({
            "ANDROID_HOME": str(self.root),
            "DESKSUITE_NDK_RETRY_DELAY_SECONDS": "0",
            "COUNT": str(self.count), "NDK": str(self.ndk),
            "FAILURES": str(failures), "INCOMPLETE": str(incomplete),
        })
        return subprocess.run(
            ["bash", str(ROOT / "tools/ensure-android-ndk.sh")],
            env=env, capture_output=True, text=True, timeout=10
        )

    def test_retry_after_truncated_download(self):
        result = self.run_check(failures=1)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.count.read_text().strip(), "2")

    def test_existing_install_is_not_downloaded_again(self):
        self.assertEqual(self.run_check().returncode, 0)
        self.assertEqual(self.run_check().returncode, 0)
        self.assertEqual(self.count.read_text().strip(), "1")

    def test_permanent_failure_never_reports_success(self):
        result = self.run_check(failures=3)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.count.read_text().strip(), "3")

    def test_partial_install_is_not_accepted(self):
        result = self.run_check(incomplete=1)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.count.read_text().strip(), "3")


if __name__ == "__main__":
    unittest.main(verbosity=2)
