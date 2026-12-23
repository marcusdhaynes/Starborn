#!/usr/bin/env bash
set -euo pipefail
test "$RUNNER_ENVIRONMENT" = github-hosted
test "$(uname -m)" = aarch64
DIR=/tmp/starborn-arm-redroid
mkdir -p "$DIR"
PKG=com.marcusdhaynes.starborn
APK=sur/dist/android/Starborn-sur-v0.1.0-android.apk
OLD=/tmp/starborn-previous.apk
# Upstream project docs explicitly name this image tag. Independently cross-
# checked Docker Hub tag API and official registry index+ARM64 raw manifest.
IMAGE=redroid/redroid@sha256:dc2024a999dd0acb1112a23cddc9537ec8cb60a0dbe5a87ce9fbd75a2f5e94d2
NAME="starborn-arm-test-$GITHUB_RUN_ID"
# Only the official binder kernel module already present on this disposable
# runner; no custom kernels, privileged fallback, host networking or mounts.
modinfo binder_linux >/dev/null
sudo modprobe binder_linux devices=binder,hwbinder,vndbinder
grep -q binder /proc/filesystems
docker version --format '{{.Server.Arch}}' | grep -Fx arm64
docker pull --platform linux/arm64 "$IMAGE"
test "$(docker image inspect "$IMAGE" --format '{{.Architecture}}')" = arm64
docker image inspect "$IMAGE" --format '{{json .RepoDigests}}' | tee "$DIR/image-digest.txt"
grep -Fq 'sha256:dc2024a999dd0acb1112a23cddc9537ec8cb60a0dbe5a87ce9fbd75a2f5e94d2' "$DIR/image-digest.txt"
# Native Android container requires upstream documented privileged mode.
# Disposable hosted runner only, no host mounts/ports/env credentials,
# data is temporary container tmpfs and app network is disconnected.
cleanup(){
 local exitcode=$?
 if docker inspect "$NAME" >/dev/null 2>&1; then
  timeout 10s docker exec "$NAME" /system/bin/logcat -d -v brief -s AndroidRuntime:E chromium:W System.err:W > "$DIR/guest-logcat.txt" 2>&1 || true
  timeout 10s docker logs --tail 100 "$NAME" > "$DIR/container-tail.txt" 2>&1 || true
  docker rm -f "$NAME" >/dev/null || true
 fi
 return "$exitcode"
}
trap cleanup EXIT
docker run -d --platform linux/arm64 --pull never --name "$NAME" \
  --privileged --network none --tmpfs /data:rw,exec,size=4g \
  "$IMAGE" androidboot.use_memfd=true androidboot.redroid_gpu_mode=guest \
  androidboot.redroid_width=1280 androidboot.redroid_height=800 androidboot.redroid_dpi=160
test "$(docker inspect "$NAME" --format '{{.HostConfig.NetworkMode}}')" = none
test "$(docker inspect "$NAME" --format '{{len .HostConfig.Binds}}')" = 0
test "$(docker inspect "$NAME" --format '{{len .HostConfig.PortBindings}}')" = 0
a(){ timeout --kill-after=3s 15s docker exec -i "$NAME" "$@"; }
prop(){ a getprop "$1" | tr -d '\r'; }
booted=false
for i in $(seq 1 60); do
 if test "$(prop sys.boot_completed 2>/dev/null || true)" = 1; then booted=true;break;fi
 test "$(docker inspect "$NAME" --format '{{.State.Running}}')" = true
 sleep 2
done
test "$booted" = true
test "$(a uname -m | tr -d '\r')" = aarch64
test "$(prop ro.product.cpu.abi)" = arm64-v8a
test "$(prop ro.build.version.sdk)" = 35
bridge="$(prop ro.dalvik.vm.native.bridge)"
[[ -z "$bridge" || "$bridge" = 0 ]]
echo "Native Android API35 arm64-v8a, native bridge absent; NOT certified phone or Play Protect test"
a ip route > "$DIR/routes.txt"
! grep -E '^default ' "$DIR/routes.txt"
a dumpsys webviewupdate | tee "$DIR/webview.txt"
grep -q 'Current WebView package' "$DIR/webview.txt"
! grep -qi 'Current WebView package.*null' "$DIR/webview.txt"
test -z "$(a pm list packages "$PKG" | tr -d '\r')"
a settings put global animator_duration_scale 0
a settings put global window_animation_scale 0
a settings put global transition_animation_scale 0
a settings put system accelerometer_rotation 0
a settings put system user_rotation 1
a wm size 1280x800
a wm density 160
a mkdir -p /data/local/tmp
# Docker cp deliberately cannot write into the private tmpfs mount view.
# Stream the exact APK bytes through shell stdin within the guest instead.
timeout --kill-after=3s 45s docker exec -i "$NAME" sh -c 'umask 022; cat > /data/local/tmp/previous.apk' < "$OLD"
timeout --kill-after=3s 45s docker exec -i "$NAME" sh -c 'umask 022; cat > /data/local/tmp/next.apk' < "$APK"
printf '%s\n' 'Native Android package manager uses same exact bytes'
a sha256sum /data/local/tmp/previous.apk /data/local/tmp/next.apk | tee "$DIR/container-apk-hashes.txt"
grep -F '824a7dcf387351c3f83838a9b292d62088d2cdc08f4a31c60fad8b5469846b0f' "$DIR/container-apk-hashes.txt"
grep -F 'e6768249aaa867b02c4f63d08920214af85a86c9ee1580e5f36f131a1f3eb24a' "$DIR/container-apk-hashes.txt"
snap(){ a screencap -p > "$DIR/$1.png"; python3 - "$DIR/$1.png" <<'PY'
from PIL import Image
import sys
im=Image.open(sys.argv[1]);im.verify()
PY
}
launch(){ a am start -W -n "$PKG/.MainActivity" | tee "$DIR/$1-start.txt";sleep 4;a pidof "$PKG";snap "$1"; }
dump(){ a rm -f /data/local/tmp/star-ui.xml; timeout --kill-after=3s 12s docker exec "$NAME" uiautomator dump --compressed /data/local/tmp/star-ui.xml >/dev/null || return 1;a cat /data/local/tmp/star-ui.xml > "$DIR/ui.xml"; }
ui(){
 local query="$1"
 dump || return 1
 QUERY="$query" python3 - "$DIR/ui.xml" <<'PY'
import os,re,sys,xml.etree.ElementTree as E
q=os.environ['QUERY'].casefold()
for n in E.parse(sys.argv[1]).iter('node'):
 if any(x.strip().casefold()==q for x in (n.attrib.get('text',''),n.attrib.get('content-desc',''))):
  b=list(map(int,re.findall(r'\d+',n.attrib.get('bounds',''))))
  if len(b)==4 and b[2]>b[0] and b[3]>b[1]:
   print(*b);sys.exit(0)
sys.exit(1)
PY
}
tap(){ local bounds l t r b; bounds="$(ui "$1")" || return 1;read -r l t r b <<< "$bounds";a input tap "$(((l+r)/2))" "$(((t+b)/2))"; }
open_settings(){
 local tag="$1" width x y
 if ui Light >/dev/null && ui Dark >/dev/null; then return 0;fi
 if ui 'Retrieve Map' >/dev/null; then tap 'Retrieve Map' || return 1;sleep 2;fi
 snap "$tag-map" || return 1
 width="$(python3 -c 'from PIL import Image; import sys;print(Image.open(sys.argv[1]).width)' "$DIR/$tag-map.png")"
 x=$((width/2))
 for y in 48 60 84 108; do
   a input swipe "$x" "$y" "$x" "$y" 850 || return 1
   if ui Light >/dev/null && ui Dark >/dev/null;then snap "$tag-settings";return 0;fi
 done
 return 1
}
luma(){
 local bounds l t r b
 bounds="$(ui Light)" || return 1;read -r l t r b <<< "$bounds"
 snap theme || return 1
 BOUNDS="$l $t $r $b" python3 - "$DIR/theme.png" <<'PY'
from PIL import Image
import statistics,sys,os
im=Image.open(sys.argv[1]).convert('RGB').crop(tuple(map(int,os.environ['BOUNDS'].split())))
print(round(statistics.median(sum(p)/3 for p in im.getdata())))
PY
}
echo 'Stage ARM exact fresh candidate'
a pm install /data/local/tmp/next.apk | grep -Fx Success
a dumpsys package "$PKG" | grep 'versionCode=100001'
launch fresh
fresh_ok=false
if open_settings fresh;then fresh_ok=true;echo 'Fresh candidate native ARM UI settings pass';else echo 'Fresh candidate visible settings not verified';fi
# If container still healthy, compare old native APK regardless of UI failure.
a pm uninstall "$PKG" | grep -Fx Success
echo 'Stage ARM exact old legacy v0.1.28 baseline'
a pm install /data/local/tmp/previous.apk | grep -Fx Success
a dumpsys package "$PKG" | grep 'versionCode=1028'
launch old
open_settings old
tap Dark
sleep 2
dark="$(luma)"
tap Light
sleep 2
light="$(luma)"
test "$light" -gt 125
test "$((light-dark))" -gt 45
a am force-stop "$PKG"
launch old-restart
open_settings old-restart
test "$(luma)" -gt 125
old_install="$(a dumpsys package "$PKG" | grep -m1 firstInstallTime | tr -d '\r')"
test -n "$old_install"
# Same package signature enforced by Android native package manager; no -d
# version downgrade, no clear data, no force/signature bypass.
a pm install -r /data/local/tmp/next.apk | grep -Fx Success
a dumpsys package "$PKG" | grep 'versionCode=100001'
new_install="$(a dumpsys package "$PKG" | grep -m1 firstInstallTime | tr -d '\r')"
test "$old_install" = "$new_install"
launch upgraded
open_settings upgraded
test "$(luma)" -gt 125
test "$fresh_ok" = true
echo 'PASS native ARM Android container: fresh candidate UI, exact ARM legacy v0.1.28 launch, visible theme persisted after restart and signer-checked same-install upgrade. Not a physical device or silent content update qualification.'
