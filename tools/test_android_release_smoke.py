#!/usr/bin/env python3
"""Host regression tests for Android smoke-test evidence parsing."""
import unittest
import xml.etree.ElementTree as ET

from android_release_smoke import PACKAGE, app_crashed, center, matching_node


class SmokeEvidenceTest(unittest.TestCase):
    def test_flutter_semantics_and_native_text(self):
        xml = f'''<hierarchy>
          <node package="other.app" text="Start scanning" bounds="[0,0][10,10]" />
          <node package="{PACKAGE}" content-desc="Start scanning&#10;Button" bounds="[10,20][110,60]" />
          <node package="{PACKAGE}" text="Import image" bounds="[0,0][10,10]" />
        </hierarchy>'''
        self.assertEqual(center(matching_node(xml, "Start scanning")), ("60", "40"))
        self.assertIsNotNone(matching_node(xml, "Import image"))
        self.assertIsNone(matching_node(xml, "Missing"))
        self.assertIsNone(matching_node(xml, "Start"))

    def test_invalid_bounds(self):
        for bounds in ("", "[1,1][1,2]", "[9,9][3,4]"):
            with self.assertRaises(AssertionError):
                center(ET.Element("node", bounds=bounds))

    def test_detects_app_crash_but_not_other_apps(self):
        self.assertTrue(app_crashed(f"Process: {PACKAGE}, PID: 42", ""))
        self.assertTrue(app_crashed(f">>> {PACKAGE} <<<", ""))
        self.assertTrue(app_crashed("", f"I/am_anr: [0,42,{PACKAGE},0,timeout]"))
        self.assertTrue(app_crashed("", f"I/am_crash: [0,42,{PACKAGE},0]"))
        self.assertFalse(app_crashed("Process: com.android.settings, PID: 42", ""))
        self.assertFalse(app_crashed("", f"I/am_anr: [0,42,{PACKAGE}.other,0]"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
