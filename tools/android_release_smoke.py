#!/usr/bin/env python3
"""Smoke-test the actual CI-signed release APK on a disposable Android emulator.

This is a startup/navigation check, not certification of scanner, PDF or Office
output. Never run against a personal device: the script changes network state.
"""
import argparse
from pathlib import Path
import re
import subprocess
import time
import xml.etree.ElementTree as ET

PACKAGE = "com.zamcan.desksuite"
ACTIVITY = PACKAGE + "/.MainActivity"
DUMP = "/data/local/tmp/desksuite-smoke.xml"


def adb(*args, timeout=45):
    return subprocess.check_output(
        ["adb", *args], stderr=subprocess.STDOUT, timeout=timeout
    ).decode("utf-8", errors="replace").strip()


def matching_node(xml, label):
    for node in ET.fromstring(xml).iter("node"):
        if node.get("package") != PACKAGE:
            continue
        labels = (node.get("text", "") + "\n" + node.get("content-desc", "")).splitlines()
        if label in (value.strip() for value in labels):
            return node
    return None


def center(node):
    match = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
    if not match:
        raise AssertionError("UI node has no valid bounds")
    x1, y1, x2, y2 = map(int, match.groups())
    if x2 <= x1 or y2 <= y1:
        raise AssertionError("UI node has empty bounds")
    return str((x1 + x2) // 2), str((y1 + y2) // 2)


def app_crashed(crash_log, event_log):
    escaped = re.escape(PACKAGE)
    return bool(
        re.search(r"Process:\s*" + escaped + r"(?:[:,\s]|$)", crash_log)
        or re.search(r">>>\s*" + escaped + r"(?:[:\s])", crash_log)
        or re.search(r"\bam_(?:crash|anr)\b.*\b" + escaped + r"(?:[:,\]\s]|$)", event_log)
    )


def wait_for_ui(label, evidence, timeout=90):
    deadline = time.monotonic() + timeout
    last = ""
    while time.monotonic() < deadline:
        try:
            adb("shell", "rm", "-f", DUMP)
            adb("shell", "uiautomator", "dump", DUMP, timeout=25)
            last = adb("shell", "cat", DUMP)
            evidence.write_text(last, encoding="utf-8")
            node = matching_node(last, label)
            if node is not None:
                return node
        except (subprocess.SubprocessError, ET.ParseError):
            pass
        time.sleep(2)
    raise AssertionError(f"Workspace did not expose {label!r}; inspect captured UI/logs")


def launch():
    result = adb("shell", "am", "start", "-W", "-n", ACTIVITY, timeout=60)
    if not re.search(r"(?m)^Status:\s*ok\s*$", result):
        raise AssertionError("Android could not start MainActivity: " + result)


def verify_running():
    if not adb("shell", "pidof", PACKAGE):
        raise AssertionError("DeskSuite process is absent")
    resumed = adb("shell", "dumpsys", "activity", "activities")
    if not any(
        PACKAGE + "/" in line
        for line in resumed.splitlines()
        if "ResumedActivity" in line or "resumedActivity" in line
    ):
        raise AssertionError("DeskSuite is not the resumed Android activity")


def screenshot(path):
    with path.open("wb") as output:
        subprocess.run(["adb", "exec-out", "screencap", "-p"], stdout=output,
                       check=True, timeout=30)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("evidence", type=Path)
    args = parser.parse_args()
    if not args.apk.is_file() or args.apk.stat().st_size == 0:
        raise AssertionError("APK missing or empty")
    if not adb("get-serialno").startswith("emulator-"):
        raise AssertionError("Refusing to change network state on a physical device")
    args.evidence.mkdir(parents=True, exist_ok=True)
    if adb("shell", "getprop", "sys.boot_completed") != "1":
        raise AssertionError("Emulator is not fully booted")

    try:
        adb("install", "-r", str(args.apk), timeout=120)
        # Reset only the disposable test package, never a real user's data.
        if adb("shell", "pm", "clear", PACKAGE) != "Success":
            raise AssertionError("Could not clear the CI test installation")
        adb("shell", "cmd", "connectivity", "airplane-mode", "enable")
        adb("shell", "svc", "wifi", "disable")
        adb("shell", "svc", "data", "disable")
        if adb("shell", "settings", "get", "global", "airplane_mode_on") != "1":
            raise AssertionError("Could not enable airplane mode")
        adb("logcat", "-b", "crash", "-b", "events", "-c")

        launch()
        start = wait_for_ui("Start scanning", args.evidence / "home.xml")
        verify_running()
        screenshot(args.evidence / "home.png")
        print("PASS: clean installation opens Home in airplane mode", flush=True)

        adb("shell", "input", "tap", *center(start))
        wait_for_ui("Import image", args.evidence / "scanner.xml")
        verify_running()
        screenshot(args.evidence / "scanner.png")
        print("PASS: Home opens the real Scanner workspace offline", flush=True)

        adb("shell", "am", "force-stop", PACKAGE)
        launch()
        wait_for_ui("Start scanning", args.evidence / "restart.xml")
        verify_running()
        screenshot(args.evidence / "restart.png")
        print("PASS: process restart reopens Home offline", flush=True)
    finally:
        crash = adb("logcat", "-b", "crash", "-d", "-v", "brief")
        events = adb("logcat", "-b", "events", "-d", "-v", "brief")
        (args.evidence / "crash.log").write_text(crash, encoding="utf-8")
        (args.evidence / "events.log").write_text(events, encoding="utf-8")
        if app_crashed(crash, events):
            raise AssertionError("DeskSuite crash or ANR detected in Android logs")


if __name__ == "__main__":
    main()
