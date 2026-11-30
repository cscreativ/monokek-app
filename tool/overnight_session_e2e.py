#!/usr/bin/env python3
"""Plays "the night" around integration_test/overnight_session_test.dart on a USB phone.

Prerequisites: the monokek stack runs locally (http://127.0.0.1:8090) with IDENTITY_POS_ACCESS_TOKEN_MINUTES=1 (so the
access token really expires during the sleep), one adb device, and ../monokek-deploy/.env for the POS secret.
It temporarily changes two device settings (screen timeout, stay-awake-while-charging) and ALWAYS restores them,
plus the adb reverse tunnel, Doze state and the screen.
"""
import re, subprocess, sys, threading, time, os

DEVICE = os.environ.get("ADB_DEVICE") or subprocess.run(["adb", "devices"], capture_output=True, text=True).stdout.split("\n")[1].split("\t")[0]
SLEEP, WAKELOCK = 150, 45
FORCE_DOZE = os.environ.get("FORCE_DOZE") == "1"
here = os.path.dirname(os.path.abspath(__file__))
secret = next(l.split("=", 1)[1].strip() for l in open(os.path.join(here, "../../monokek-deploy/.env")) if l.startswith("IDENTITY_POS_CLIENT_SECRET="))

def adb(*a, check=False):
    return subprocess.run(["adb", "-s", DEVICE, *a], capture_output=True, text=True).stdout.strip()
def sh(cmd): return adb("shell", cmd)
def wakefulness(): return (re.search(r"mWakefulness=(\w+)", sh("dumpsys power")) or [None, "?"])[1]
def wake():
    sh("input keyevent KEYCODE_WAKEUP"); time.sleep(1); sh("wm dismiss-keyguard")

orig_timeout = sh("settings get system screen_off_timeout")
orig_stay = sh("settings get global stay_on_while_plugged_in")
verdicts = []
def verdict(name, ok, detail=""):
    verdicts.append((name, ok)); print(f"[HOST] {'PASS' if ok else 'FAIL'} {name} {detail}", flush=True)

def short_timeout(): sh("settings put global stay_on_while_plugged_in 0"); sh("settings put system screen_off_timeout 15000")
def normal_timeout(): sh(f"settings put system screen_off_timeout {orig_timeout}"); sh(f"settings put global stay_on_while_plugged_in {orig_stay}")

def restore():
    adb("reverse", "tcp:8090", "tcp:8090"); sh("cmd deviceidle unforce"); sh("dumpsys battery reset")
    sh(f"settings put system screen_off_timeout {orig_timeout}"); sh(f"settings put global stay_on_while_plugged_in {orig_stay}"); wake()

try:
    adb("reverse", "tcp:8090", "tcp:8090")
    wake()  # NB: the short screen timeout is only applied during the wakelock phases: a Flutter test cannot pump frames on a dark screen
    p = subprocess.Popen(["flutter", "test", "integration_test/overnight_session_test.dart", "-d", DEVICE,
                          f"--dart-define=POS_CLIENT_SECRET={secret}", f"--dart-define=SLEEP_SECONDS={SLEEP}", f"--dart-define=WAKELOCK_SECONDS={WAKELOCK}"],
                         cwd=os.path.join(here, ".."), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    threading.Timer(35 * 60, p.kill).start()  # watchdog: never hang for ever
    for line in p.stdout:
        line = line.rstrip()
        print(line.replace(secret, "***"), flush=True)
        m = re.search(r"MARK:(\w+):?(\w*)", line)
        if not m: continue
        kind, who = m.group(1), m.group(2)
        if kind == "SLEEP_BEGIN":
            time.sleep(1); adb("reverse", "--remove", "tcp:8090"); sh("input keyevent KEYCODE_SLEEP"); time.sleep(1)
            if FORCE_DOZE: sh("dumpsys battery unplug"); sh("cmd deviceidle force-idle")  # off by default: it makes TECNO kill the app
            print(f"[HOST] night begins for {who}: network cut, screen {wakefulness()}, doze={sh('cmd deviceidle get deep')}", flush=True)
            def morning(who=who):
                time.sleep(SLEEP - 12)
                sh("cmd deviceidle unforce"); sh("dumpsys battery reset"); adb("reverse", "tcp:8090", "tcp:8090"); wake()
                print(f"[HOST] morning for {who}: network back, screen {wakefulness()}", flush=True)
            threading.Thread(target=morning, daemon=True).start()
        elif kind == "WAKELOCK_BEGIN":
            short_timeout(); wake(); time.sleep(WAKELOCK - 12)
            w = wakefulness()
            if who == "control": verdict("control: without a wakelock the screen turns itself off", w != "Awake", f"(wakefulness={w})")
            if who == "kitchen": verdict("kitchen: screen stays on past the 15 s timeout", w == "Awake", f"(wakefulness={w})")
            if who == "released": verdict("after kitchen sign-out the screen can sleep again", w != "Awake", f"(wakefulness={w})")
            normal_timeout(); wake()
        elif kind == "MORNING_OK":
            verdict(f"{who}: session survived the night", True)
    rc = p.wait()
    verdict("test run exit code 0", rc == 0, f"(rc={rc})")
finally:
    restore()
bad = [n for n, ok in verdicts if not ok]
print("\n[HOST] SUMMARY:", "ALL PASS" if not bad else f"FAILED: {bad}", f"({len(verdicts)} checks)")
sys.exit(1 if bad else 0)
