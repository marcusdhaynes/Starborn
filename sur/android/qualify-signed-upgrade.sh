#!/usr/bin/env bash
set -euo pipefail
PKG=com.marcusdhaynes.starborn
APK=sur/dist/android/Starborn-sur-v0.1.0-android.apk
OLD=/tmp/starborn-previous.apk
test -s "$APK"; test -s "$OLD"
test "${RUNNER_ENVIRONMENT:-}" = github-hosted || { echo "Hosted disposable runner required" >&2; exit 1; }
# Bound every ADB operation, including failure diagnostics. Never operate
# on a physical device or any preexisting user-data environment.
ADB_BIN="$(command -v adb)"
SERIAL="$(timeout --kill-after=5s 25s "$ADB_BIN" get-serialno | tr -d '\r')"
[[ "$SERIAL" == emulator-* ]] || { echo "Refusing non-emulator device" >&2; exit 1; }
adb() {
  local limit=25 status=0
  case "${1:-}" in
    install|uninstall) limit=90 ;;
    wait-for-device) limit=40 ;;
    logcat|pull|exec-out) limit=20 ;;
  esac
  timeout --kill-after=5s "${limit}s" "$ADB_BIN" -s "$SERIAL" "$@" || status=$?
  if [ "$status" -eq 124 ] || [ "$status" -eq 137 ]; then
    echo "ADB operation timed out: ${1:-unknown} (${limit}s)" >&2
  fi
  return "$status"
}
test "$(adb shell getprop ro.kernel.qemu | tr -d '\r')" = 1 || { echo "Refusing non-emulator device" >&2; exit 1; }
# On failure, record the emulator's synthetic UI tree and relevant WebView errors.
diag(){ local code=$?; if [ "$code" -ne 0 ]; then
 adb shell uiautomator dump /sdcard/sur-failure.xml >/dev/null 2>&1 || true
 adb shell cat /sdcard/sur-failure.xml 2>/dev/null || true
 adb logcat -d -v brief -s chromium:V AndroidRuntime:E System.err:W | tail -n 160 || true
 fi; return "$code"; }
trap diag EXIT
trap 'exit 124' TERM INT
adb wait-for-device
echo "Emulator ABI list: $(adb shell getprop ro.product.cpu.abilist)"
adb shell svc wifi disable
adb shell svc data disable
adb shell settings put system accelerometer_rotation 0
adb shell settings put system user_rotation 1
adb shell wm size 1280x800
adb shell wm density 160
launch() { adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null; sleep 3; adb shell pidof "$PKG"; }
ui() {
  local query="$1" attempts="${2:-10}" attempt
  for attempt in $(seq 1 "$attempts"); do
    rm -f /tmp/star-ui.xml
    # A timed-out or failed dump must not reuse a previous hierarchy.
    adb shell rm -f /sdcard/star-ui.xml >/dev/null 2>&1 || { sleep 1; continue; }
    if ! adb shell uiautomator dump /sdcard/star-ui.xml >/dev/null 2>&1; then sleep 1; continue; fi
    if ! adb pull /sdcard/star-ui.xml /tmp/star-ui.xml >/dev/null 2>&1; then sleep 1; continue; fi
    if QUERY="$query" python3 - <<'PY'
import os,re,sys,xml.etree.ElementTree as E
q=os.environ['QUERY'].casefold()
try:
 for n in E.parse('/tmp/star-ui.xml').iter('node'):
  if any(a.strip().casefold()==q for a in (n.attrib.get('text',''),n.attrib.get('content-desc',''))):
   b=list(map(int,re.findall(r'\d+',n.attrib['bounds'])))
   if len(b)==4 and b[2]>b[0] and b[3]>b[1]:
    print(*b);sys.exit(0)
except (OSError,E.ParseError): pass
sys.exit(1)
PY
    then return 0; fi
    sleep 1
  done
  return 1
}
tap_ui() { local l t r b; read -r l t r b <<< "$(ui "$1")"; adb shell input tap "$(((l+r)/2))" "$(((t+b)/2))"; }
open_settings() {
  local l t r b size width height x y
  if ui "Light" 1 >/dev/null && ui "Dark" 1 >/dev/null; then return 0; fi
  # Current app starts at the tabletop (Nov 2026 migration); the dashboard
  # circle is intentionally not shown until the actual Retrieve Map action.
  if ui "Retrieve Map" 4 >/dev/null; then tap_ui "Retrieve Map"; sleep 2; fi
  adb exec-out screencap -p >/tmp/star-screen.png
  read -r width height <<< "$(python3 - <<'PY'
from PIL import Image
print(*Image.open('/tmp/star-screen.png').size)
PY
)"
  x=$((width/2))
  # Exact legacy App.tsx default un-restructured vertical layout: top-center
  # 88px circle; 500ms hold opens settings. Try system bar offset variants.
  for y in 48 60 72 84 96 108; do
    adb shell input swipe "$x" "$y" "$x" "$y" 850
    if ui "Light" 2 >/dev/null && ui "Dark" 2 >/dev/null; then return 0; fi
  done
  echo "Cannot open visible Starborn settings via native long press" >&2; return 1
}
theme_luma() {
  local l t r b
  read -r l t r b <<< "$(ui "Light")"
  adb exec-out screencap -p >/tmp/star-screen.png
  BOUNDS="$l $t $r $b" python3 - <<'PY'
from PIL import Image
import os,statistics
l,t,r,b=map(int,os.environ['BOUNDS'].split())
im=Image.open('/tmp/star-screen.png').convert('RGB')
crop=im.crop((l,t,r,b))
print(round(statistics.median((p[0]+p[1]+p[2])/3 for p in crop.getdata())))
PY
}
assert_light() { local n; n=$(theme_luma); test "$n" -gt 125 || { echo "Light theme not visibly retained: luma=$n" >&2; exit 1; }; }
echo "Stage: fresh signed candidate offline install and settings"
installed="$(adb shell pm list packages "$PKG" | tr -d '\r')"
if grep -Fxq "package:$PKG" <<< "$installed"; then echo "Refusing a preexisting Starborn install" >&2; exit 1; fi
adb install "$APK"
launch
open_settings
echo "Stage: exact official .28 legacy install"
adb uninstall "$PKG"
if ! adb install "$OLD"; then
  echo "Exact official .28 legacy APK could not install; do not substitute a fixture or mark ABI/data compatibility proven." >&2
  exit 1
fi
launch
open_settings
echo "Stage: visible legacy theme change"
tap_ui "Dark"
sleep 1
DARK=$(theme_luma)
tap_ui "Light"
sleep 1
LIGHT=$(theme_luma)
test "$LIGHT" -gt 125; test "$((LIGHT-DARK))" -gt 45
echo "Stage: legacy process restart and theme retention"
adb shell am force-stop "$PKG"
launch
open_settings
assert_light
old_install=$(adb shell dumpsys package "$PKG" | grep -m1 firstInstallTime | tr -d '\r')
echo "Stage: exact same-package signed candidate replacement"
adb install -r "$APK"
new_install=$(adb shell dumpsys package "$PKG" | grep -m1 firstInstallTime | tr -d '\r')
test -n "$old_install"; test "$old_install" = "$new_install"
launch
open_settings
assert_light
echo "PASS: offline fresh candidate UI, exact official .28 launch, synthetic visible local theme changed/persisted, same-install upgrade retained theme."
# This checks a local preference only. No cloud account, OAuth, or native bundle update parity proof.
