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

if [ "${PROBE:-true}" = "true" ]; then
  echo "== probe: app data and hashes"
  adb root > /dev/null 2>&1 || true
  sleep 3
  timeout 30 adb wait-for-device || true
  P="$OUT/${NAME}-${RUN}-probe.txt"
  {
    echo "## files under the app data dir (depth 3)"
    timeout 30 adb shell "find /data/data/$PKG -maxdepth 3 -type f 2>/dev/null | head -40"
    echo "## page image count (p*.webp)"
    timeout 30 adb shell "find /data/data/$PKG -name 'p*.webp' 2>/dev/null | wc -l"
    echo "## du + ls of files dir"
    timeout 30 adb shell "du -sh /data/data/$PKG/files 2>/dev/null; ls -l /data/data/$PKG/files 2>/dev/null | head -30"
    echo "## shared_prefs (the app stores lastResult here)"
    timeout 30 adb shell "cat /data/data/$PKG/shared_prefs/*.xml 2>/dev/null"
    echo "## full tree with sizes (depth 2)"
    timeout 30 adb shell "ls -lR /data/data/$PKG 2>/dev/null | head -60"
    echo "## cache/pack listing (the staging copies) + sizes"
    timeout 30 adb shell "ls -l /data/data/$PKG/cache/pack 2>/dev/null"
    echo "## sha256 of every file in cache/pack"
    timeout 180 adb shell "for f in /data/data/$PKG/cache/pack/*; do [ -f \"\$f\" ] && sha256sum \"\$f\"; done"
    echo "## expected part size from the apk: 22895036 bytes each"
    echo "## sha256 of anything the app wrote (.bin/.pack/.zip, depth 1-2)"
    timeout 180 adb shell "for f in /data/data/$PKG/files/*.bin /data/data/$PKG/files/*.pack /data/data/$PKG/files/*.zip /data/data/$PKG/files/*/*.bin /data/data/$PKG/files/*/*.pack; do [ -f \"\$f\" ] && sha256sum \"\$f\"; done"
  } | tee "$P"

  echo "## sha256 of the pack inside the INSTALLED apk"
  APK_PATH="$(timeout 30 adb shell pm path "$PKG" | sed 's/package://' | tr -d '\r' | head -1)"
  echo "installed apk: $APK_PATH" | tee -a "$P"
  if timeout 300 adb pull "$APK_PATH" /tmp/installed.apk > /dev/null 2>&1; then
    rm -rf /tmp/apkx && mkdir -p /tmp/apkx
    ( cd /tmp && unzip -o -q installed.apk 'assets/pack/*' -d apkx ) || true
    if [ -f /tmp/apkx/assets/pack/part1.bin ]; then
      cat /tmp/apkx/assets/pack/part1.bin /tmp/apkx/assets/pack/part2.bin \
          /tmp/apkx/assets/pack/part3.bin /tmp/apkx/assets/pack/part4.bin > /tmp/pack.bin
      ls -l /tmp/pack.bin | tee -a "$P"
      sha256sum /tmp/pack.bin | tee -a "$P"
    else
      echo "no assets/pack/part1.bin inside the installed APK" | tee -a "$P"
      find /tmp/apkx -maxdepth 3 | head -20 | tee -a "$P"
    fi
  else
    echo "could not pull the installed apk" | tee -a "$P"
  fi

  echo "## tagged log (MUSHAFPACK) and a grep over the whole buffer"
  timeout 30 adb logcat -d -s MUSHAFPACK:V > "$OUT/${NAME}-${RUN}-taglog.txt" 2>&1 || true
  wc -l "$OUT/${NAME}-${RUN}-taglog.txt" || true
  cat "$OUT/${NAME}-${RUN}-taglog.txt" || true
  timeout 30 adb logcat -d 2>/dev/null | grep -i 'MUSHAFPACK\|copyAsset\|part1.bin\|part2.bin' > "$OUT/${NAME}-${RUN}-grep.txt" 2>&1 || true
  echo "-- grep hits: $(wc -l < "$OUT/${NAME}-${RUN}-grep.txt" 2>/dev/null || echo 0)"
  head -40 "$OUT/${NAME}-${RUN}-grep.txt" || true
  echo "## app log, filtered by pid"
  PID="$(timeout 20 adb shell pidof "$PKG" | tr -d '\r')"
  echo "pid=$PID"
  if [ -n "$PID" ]; then
    timeout 30 adb logcat -d --pid="$PID" > "$OUT/${NAME}-${RUN}-applog.txt" 2>&1 || true
    wc -l "$OUT/${NAME}-${RUN}-applog.txt" || true
    tail -30 "$OUT/${NAME}-${RUN}-applog.txt" || true
  fi
fi

echo "== done"
