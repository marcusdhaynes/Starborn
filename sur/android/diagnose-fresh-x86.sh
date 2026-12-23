#!/usr/bin/env bash
set -euo pipefail
PKG=com.marcusdhaynes.starborn
APK=sur/dist/android/Starborn-sur-v0.1.0-android.apk
DIR=/tmp/starborn-fresh-x86
mkdir -p "$DIR"
test "$RUNNER_ENVIRONMENT" = github-hosted
ADB="$(command -v adb)"
serial="$(timeout 15s "$ADB" get-serialno | tr -d '\r')"
[[ "$serial" == emulator-* ]]
a(){ timeout --kill-after=3s 15s "$ADB" -s "$serial" "$@"; }
prop(){ a shell getprop "$1" | tr -d '\r'; }
test "$(prop ro.kernel.qemu)" = 1
test "$(prop ro.build.version.sdk)" = 34
test "$(prop ro.product.cpu.abi)" = x86_64
abi="$(prop ro.product.cpu.abilist)"
bridge="$(prop ro.dalvik.vm.native.bridge)"
printf 'API34 AOSP ABI=%s bridge=%s\n' "$abi" "$bridge"
! grep -Eq '(^|,)arm' <<< "$abi"
[[ -z "$bridge" || "$bridge" = 0 ]]
test -z "$(a shell pm list packages "$PKG" | tr -d '\r')"
a shell svc wifi disable
a shell svc data disable
a shell settings put system accelerometer_rotation 0
a shell settings put system user_rotation 1
a shell wm size 1280x800
a shell wm density 160
a shell dumpsys webviewupdate > "$DIR/webview-provider.txt"
a shell dumpsys activity activities | grep -E 'topResumedActivity|mResumedActivity' > "$DIR/baseline-activity.txt" || true
# Capture relevant guest diagnostics to the host continuously before launch,
# rather than trying ADB logcat only after the emulator process has disappeared.
timeout --kill-after=3s 300s "$ADB" -s "$serial" logcat -v brief -s AndroidRuntime:E chromium:W System.err:W > "$DIR/guest-logcat.txt" 2>&1 &
LOGPID=$!
trap 'kill "$LOGPID" 2>/dev/null || true; wait "$LOGPID" 2>/dev/null || true' EXIT
snap(){
  a exec-out screencap -p > "$DIR/$1.png"
  python3 - "$DIR/$1.png" <<'PY'
from PIL import Image
import sys
im=Image.open(sys.argv[1]);im.verify()
print('Screenshot validated:',sys.argv[1])
PY
}
snap baseline-0
sleep 12
test "$(a get-state | tr -d '\r')" = device
snap baseline-12
echo 'BASELINE: pure x86 emulator stable before Starborn installation'
timeout --kill-after=5s 90s "$ADB" -s "$serial" install "$APK"
a shell am start -W -n "$PKG/.MainActivity" | tee "$DIR/start.txt"
for i in 2 5 10 20; do
  sleep 3
  printf 'Fresh launch observation %s: ' "$i"
  a shell pidof "$PKG" | tee "$DIR/pid-$i.txt"
  a shell dumpsys activity activities | grep -E 'topResumedActivity|mResumedActivity' | tee "$DIR/activity-$i.txt" || true
  snap "candidate-$i"
done
grep -q "$PKG" "$DIR/activity-20.txt"
echo 'FRESH FOREGROUND: actual candidate process and activity sustained through screenshot period, prior to uiautomator'
dump(){
  local name="$1"
  a shell rm -f /sdcard/star-fresh.xml
  timeout --kill-after=3s 12s "$ADB" -s "$serial" shell uiautomator dump --compressed /sdcard/star-fresh.xml > "$DIR/dump-$name.txt"
  a pull /sdcard/star-fresh.xml "$DIR/$name.xml" >/dev/null
}
find_text(){
  local xml="$1" query="$2"
  QUERY="$query" python3 - "$xml" <<'PY'
import os,re,sys,xml.etree.ElementTree as E
q=os.environ['QUERY'].casefold()
for n in E.parse(sys.argv[1]).iter('node'):
 if any(a.strip().casefold()==q for a in (n.attrib.get('text',''),n.attrib.get('content-desc',''))):
  b=list(map(int,re.findall(r'\d+',n.attrib.get('bounds',''))))
  if len(b)==4 and b[2]>b[0] and b[3]>b[1]:
   print((b[0]+b[2])//2,(b[1]+b[3])//2);sys.exit(0)
sys.exit(1)
PY
}
echo 'BEGIN first bounded uiautomator diagnostic after independent screenshot proof'
dump initial
echo 'UI tree captured without losing ADB'
if coords="$(find_text "$DIR/initial.xml" 'Retrieve Map')"; then
 read -r x y <<< "$coords"
 a shell input tap "$x" "$y"
 sleep 2
 snap map
fi
# Existing UI source defines a top-center long press; one attempt each at a
# small bounded set of positions only after the first hierarchy succeeds.
opened=false
for y in 60 84; do
 a shell input swipe 640 "$y" 640 "$y" 850
 sleep 2
 snap "settings-$y"
 dump "settings-$y"
 if find_text "$DIR/settings-$y.xml" 'Light' >/dev/null && find_text "$DIR/settings-$y.xml" 'Dark' >/dev/null; then
  opened=true
  break
 fi
done
test "$opened" = true
test "$(a get-state | tr -d '\r')" = device
a shell pidof "$PKG"
echo 'PASS: exact retained signed APK fresh launch, offline visible settings on pure x86 API34. NO legacy ARM APK upgrade test or device claim.'
