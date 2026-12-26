#!/usr/bin/env bash
# Runs inside the emulator (android-emulator-runner passes it one line at a time
# to /usr/bin/sh, so all logic lives here and the action only calls `bash ci/emu-shot.sh`).
# Env from the workflow: INSTALL_APK, PKG, ACT, WAIT_SECONDS, SHOT_NAME, GITHUB_RUN_ID
set -uo pipefail

APK="${INSTALL_APK:?INSTALL_APK missing}"
PKG="${PKG:?PKG missing}"
ACT="${ACT:?ACT missing}"
WAIT="${WAIT_SECONDS:-12}"
NAME="${SHOT_NAME:-shot}"
RUN="${GITHUB_RUN_ID:-local}"
OUT="shots"
mkdir -p "$OUT"

SHOT="$OUT/${NAME}-${RUN}-01_launch.png"

# every adb call capped at 20s so a stuck call fails instead of hanging the job
adbq() { timeout 20 adb "$@"; }

echo "== devices"
adbq devices

booted=""
for i in $(seq 1 90); do
  booted="$(adbq shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')"
  if [ "$booted" = "1" ]; then echo "boot_completed=1 after $i polls"; break; fi
  if [ $((i % 6)) -eq 0 ]; then echo "waiting for boot: $i polls ($(date +%T))"; adbq devices; fi
  sleep 5
done
if [ "$booted" != "1" ]; then
  echo "BOOT FAILED after 90 polls"
  adbq devices
  exit 1
fi

adbq shell input keyevent 82 || true

echo "== install $APK"
timeout 300 adb install -r -g "$APK" > /tmp/install.txt 2>&1
tail -5 /tmp/install.txt
grep -q "Success" /tmp/install.txt || { echo "INSTALL FAILED"; exit 1; }

echo "== launch $PKG/$ACT"
timeout 90 adb shell am start -W -n "$PKG/$ACT" > /tmp/start.txt 2>&1
tail -12 /tmp/start.txt
grep -qE "Status: ok|Status: warning" /tmp/start.txt || echo "LAUNCH DID NOT REPORT ok (see above)"

sleep "$WAIT"

echo "== resumed activity"
adbq shell dumpsys activity activities 2>/dev/null \
  | grep -m3 -E 'mResumedActivity|topResumedActivity' || true

timeout 40 adb exec-out screencap -p > "$SHOT"
ls -l "$OUT"
if ! file "$SHOT" | grep -q "PNG image data"; then
  echo "SCREENSHOT IS NOT A PNG"
  file "$SHOT" || true
  exit 1
fi

# text on screen: uiautomator dump, retry once, pull the file
SECOND="${SECOND_WAIT:-0}"
if [ "$SECOND" -gt 0 ] 2>/dev/null; then
  echo "== second shot after ${SECOND}s"
  sleep "$SECOND"
  timeout 40 adb exec-out screencap -p > "$OUT/${NAME}-${RUN}-02_later.png"
  file "$OUT/${NAME}-${RUN}-02_later.png" | head -1
fi

timeout 60 adb shell uiautomator dump /sdcard/ui.xml > /tmp/uiauto.txt 2>&1 || true
tail -2 /tmp/uiauto.txt
if ! timeout 20 adb pull /sdcard/ui.xml "$OUT/${NAME}-${RUN}-ui.xml" > /dev/null 2>&1; then
  sleep 2
  timeout 60 adb shell uiautomator dump /sdcard/ui.xml > /tmp/uiauto.txt 2>&1 || true
  timeout 20 adb pull /sdcard/ui.xml "$OUT/${NAME}-${RUN}-ui.xml" > /dev/null 2>&1 || true
fi
ls -l "$OUT/${NAME}-${RUN}-ui.xml" 2>/dev/null || echo "UI DUMP MISSING (screenshot is still the evidence)"
adbq logcat -d -t 500 > "$OUT/${NAME}-${RUN}-logcat.txt" 2>/dev/null || true

echo "== crash check"
grep -E 'FATAL EXCEPTION|ANR in' "$OUT/${NAME}-${RUN}-logcat.txt" | head -5 \
  || echo "no FATAL EXCEPTION in the last 500 log lines"

echo "== ui text sample"
grep -o 'text="[^"]\+"' "$OUT/${NAME}-${RUN}-ui.xml" | head -20 || true

echo "== done"
