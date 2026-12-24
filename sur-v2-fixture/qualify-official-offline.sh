#!/usr/bin/env bash
set -euo pipefail
test "${RUNNER_ENVIRONMENT:-}" = github-hosted
PKG=com.marcusdhaynes.starborn
rawadb=$(command -v adb)
serial=$(timeout 30s "$rawadb" get-serialno|tr -d '\r'); [[ "$serial" == emulator-* ]]
adb(){ local limit=30;case "${1:-}" in install|uninstall)limit=90;;esac;timeout --kill-after=5s "${limit}s" "$rawadb" -s "$serial" "$@"; }
test "$(adb shell getprop ro.kernel.qemu|tr -d '\r')" = 1
api=$(adb shell getprop ro.build.version.sdk|tr -d '\r'); cap="$RUNNER_TEMP/starborn-proof/api-$api";mkdir -p "$cap"
failproof(){ local c=$?;if [ "$c" != 0 ];then adb exec-out screencap -p > "$cap/failure.png" || true;adb logcat -d -v brief -s chromium:W AndroidRuntime:E > "$cap/failure-log.txt" || true;fi;return "$c"; }
trap failproof EXIT
abi=$(adb shell getprop ro.product.cpu.abilist|tr -d '\r');bridge=$(adb shell getprop ro.dalvik.vm.native.bridge|tr -d '\r')
echo "Actual ABI list=$abi native bridge=$bridge"
[[ ",$abi," == *,arm64-v8a,* ]] && [[ -n "$bridge" && "$bridge" != 0 ]] || { echo 'No supported ARM64 native translation; cannot test exact official APK';exit 1;}
stable=0
for i in {1..35};do
  adb shell cmd connectivity airplane-mode enable >/dev/null 2>&1 || true
  adb shell svc wifi disable >/dev/null 2>&1 || true
  adb shell svc data disable >/dev/null 2>&1 || true
  airplane=$(adb shell settings get global airplane_mode_on 2>/dev/null|tr -d '\r'||true)
  wifi=$(adb shell settings get global wifi_on 2>/dev/null|tr -d '\r'||true)
  adb shell dumpsys connectivity > "$cap/connectivity.txt" 2>&1 || true
  if [ "$airplane" = 1 ] && [ "$wifi" = 0 ] && grep -Eiq 'Active default network: (none|null)' "$cap/connectivity.txt";then stable=$((stable+1));[ "$stable" -ge 2 ] && break;else stable=0;fi;sleep 2
done
test "$stable" -ge 2 || { echo 'Actual offline isolation unconfirmed; refuse app launch';exit 1;}
grep -Ei 'Active default network: (none|null)' "$cap/connectivity.txt"
adb shell settings put system accelerometer_rotation 0
adb shell settings put system user_rotation 1
adb shell wm size 960x600
adb shell wm density 160
# Dedicated empty AVD; kill only unrelated launcher before installing.
adb shell am force-stop com.google.android.apps.nexuslauncher || true
if adb shell pm list packages "$PKG"|grep -Fxq "package:$PKG";then echo 'Refuse preexisting installation';exit 1;fi
adb install "$RUNNER_TEMP/official.apk"|tee "$cap/install.txt";grep -x Success "$cap/install.txt"
adb shell dumpsys package "$PKG" |grep 'primaryCpuAbi=arm64-v8a'
first=$(adb shell dumpsys package "$PKG"|sed -n 's/^[[:space:]]*firstInstallTime=//p'|head -1|tr -d '\r');test -n "$first"
activity=$(adb shell cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$PKG"|tr -d '\r'|tail -1)
[[ "$activity" == "$PKG/"* ]]
dump(){
  adb shell rm -f /sdcard/starborn-ui.xml >/dev/null 2>&1 || true
  rm -f "$cap/ui.xml"
  adb shell uiautomator dump /sdcard/starborn-ui.xml >/dev/null 2>&1 && adb pull /sdcard/starborn-ui.xml "$cap/ui.xml" >/dev/null 2>&1
}
query(){
  local wanted="$1" tries="${2:-8}"
  for i in $(seq 1 "$tries");do
    if dump && python3 - "$cap/ui.xml" "$PKG" "$wanted" <<'PY'
import sys,re,xml.etree.ElementTree as E
file,pkg,wanted=sys.argv[1:]; root=E.parse(file)
def bounds(n):
 b=list(map(int,re.findall(r'\d+',n.get('bounds',''))));return b if len(b)==4 and b[2]>b[0] and b[3]>b[1] else None
# Dismiss via separately observed exact unrelated system dialog only.
for n in root.iter('node'):
 if n.get('package')!='android' or n.get('text')!="Pixel Launcher isn't responding":continue
 for x in root.iter('node'):
  if x.get('package')=='android' and x.get('resource-id')=='android:id/aerr_close' and bounds(x):
   sys.exit(2)
nodes=[n for n in root.iter('node') if n.get('package')==pkg and bounds(n)]
if wanted=='@web':
 for n in nodes:
  if n.get('class')=='android.webkit.WebView':
   print(*bounds(n));sys.exit(0)
elif wanted.startswith('@hp'):
 # Locate only actual current HP field under the HP label, not MAX or
 # TEMP or another game control. Source confirms current HP is left of MAX.
 labels=[n for n in nodes if n.get('text','').strip().casefold()=='hp']
 maximum=[n for n in nodes if n.get('text','').strip().casefold()=='max']
 if labels and maximum:
  h=bounds(labels[0]);m=bounds(maximum[0]);cx=(h[0]+h[2])/2
  candidates=[]
  for n in nodes:
   if n.get('class')!='android.widget.EditText':continue
   b=bounds(n);t=n.get('text','');center=(b[0]+b[2])/2
   if h[3]-2<=b[1]<=h[3]+55 and center<(m[0]+m[2])/2 and t.isdigit():
    candidates.append((abs(center-cx),b,t))
  if candidates:
   _,b,t=min(candidates,key=lambda x:x[0])
   if ':' not in wanted or t==wanted.split(':',1)[1]:print(*b,t);sys.exit(0)
elif wanted=='@note':
 for n in nodes:
  if n.get('class')=='android.widget.EditText' and ('campaign' in (n.get('text','')+n.get('content-desc','')).lower() or 'astral temple' in n.get('text','').lower() or 'STARBORN_OFFLINE_SYNTHETIC' in n.get('text','')):
   print(*bounds(n));sys.exit(0)
 for n in nodes:
  if n.get('class')=='android.widget.EditText':print(*bounds(n));sys.exit(0)
elif wanted.startswith('@contains:'):
 for n in nodes:
  if wanted.split(':',1)[1] in n.get('text','')+' '+n.get('content-desc',''):print(*bounds(n));sys.exit(0)
else:
 for n in nodes:
  if any(x.strip().casefold()==wanted.casefold() for x in (n.get('text',''),n.get('content-desc',''))):
   print(*bounds(n));sys.exit(0)
sys.exit(1)
PY
    then return 0; fi
    # Detect/dismiss only Pixel Launcher ANR via exact text + system Close app.
    if test -s "$cap/ui.xml";then
      local close
      if close=$(python3 - "$cap/ui.xml" <<'PY'
import sys,re,xml.etree.ElementTree as E
root=E.parse(sys.argv[1]);nodes=[n for n in root.iter('node') if n.get('package')=='android']
if not any(n.get('text')=="Pixel Launcher isn't responding" for n in nodes):sys.exit(1)
for n in nodes:
 if n.get('resource-id')=='android:id/aerr_close':
  b=list(map(int,re.findall(r'\d+',n.get('bounds',''))))
  if len(b)==4:print((b[0]+b[2])//2,(b[1]+b[3])//2);sys.exit(0)
sys.exit(1)
PY
      );then adb shell input tap $close >/dev/null;echo 'Dismissed unrelated Pixel Launcher ANR' >&2;fi
    fi
    sleep 1
  done
  return 1
}
tap(){ local l t r b;read -r l t r b <<<"$(query "$1")";adb shell input tap "$(((l+r)/2))" "$(((t+b)/2))"; }
launch(){
  adb shell am start -W -n "$activity"|tee "$cap/launch.txt"
  grep -iq 'Status: ok' "$cap/launch.txt"
  sleep 3
  adb exec-out screencap -p >"$cap/early-launch.png" || true
  query 'Retrieve Map' 7 >"$cap/retrieve-map-bounds.txt"
  adb shell dumpsys activity activities > "$cap/activities.txt"
  grep -E 'mResumedActivity|topResumedActivity' "$cap/activities.txt"|grep -F "$PKG"
  adb shell pidof "$PKG"
  adb exec-out screencap -p >"$cap/tabletop.png"
  cp "$cap/ui.xml" "$cap/tabletop.xml"
  echo 'PASS actual signed native tabletop: Retrieve Map visible, foreground process and WebView'
}
# The prior actual portrait emulator evidence showed the floating Game Sync
# button overlays the Journal icon. Do not touch that network control;
# qualify a genuine core local game statistic instead.
launch
read -r l t r b original <<<"$(query @hp 5)"
test "$original" != 7
echo "Actual before synthetic HP=$original bounds=$l,$t,$r,$b"
cp "$cap/ui.xml" "$cap/hp-before.xml"
adb shell input tap "$(((l+r)/2))" "$(((t+b)/2))"
adb shell input keyevent KEYCODE_MOVE_END
for i in $(seq 1 "${#original}");do adb shell input keyevent KEYCODE_DEL;done
adb shell input keyevent KEYCODE_MOVE_END
adb shell input text 7
query '@hp:7' 8 >/dev/null
cp "$cap/ui.xml" "$cap/hp-written.xml"
adb shell input keyevent KEYCODE_BACK || true
sleep 2
adb shell am force-stop "$PKG"
launch
query '@hp:7' 8 >/dev/null
cp "$cap/ui.xml" "$cap/hp-retained.xml"
adb exec-out screencap -p >"$cap/hp-retained.png"
after=$(adb shell dumpsys package "$PKG"|sed -n 's/^[[:space:]]*firstInstallTime=//p'|head -1|tr -d '\r');test "$first" = "$after"
adb shell dumpsys connectivity >"$cap/connectivity-after.txt";grep -Ei 'Active default network: (none|null)' "$cap/connectivity-after.txt"
echo 'PASS exact official signed Starborn local tabletop + actual synthetic HP survives cold process relaunch, offline. No login, room or network service action.'
