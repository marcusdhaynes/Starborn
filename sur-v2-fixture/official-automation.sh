#!/usr/bin/env bash
set -euo pipefail
mode="$1";shift
tools="$ANDROID_HOME/build-tools/35.0.0"
jar="$ANDROID_HOME/platforms/android-35/android.jar"
pkg=com.marcusdhaynes.starborn
fixturepkg=com.somniel.starborn.syntheticfixture
if [ "$mode" = prepare ];then
  out="$1";temp=$(mktemp -d);trap 'rm -rf "$temp"' EXIT;mkdir -p "$temp/classes" "$temp/dex"
  cat > "$temp/AndroidManifest.xml" <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.somniel.starborn.syntheticfixture">
<uses-sdk android:minSdkVersion="26" android:targetSdkVersion="35"/>
<application android:label="Synthetic offline UI fixture"/>
<instrumentation android:name=".Acceptance" android:targetPackage="com.somniel.starborn.syntheticfixture" android:functionalTest="true"/>
</manifest>
XML
  cat > "$temp/Acceptance.java" <<'JAVA'
package com.somniel.starborn.syntheticfixture;
import android.app.*;
import android.os.*;
import android.view.accessibility.AccessibilityNodeInfo;
import android.graphics.*;
import java.io.*;
import java.util.*;
public class Acceptance extends Instrumentation {
 static final String APP="com.marcusdhaynes.starborn";
 @Override public void onCreate(Bundle b){super.onCreate(b);start();}
 private void require(boolean c,String reason){if(!c)throw new AssertionError(reason);}
 private void progress(String s){Bundle b=new Bundle();b.putString("stream","\nSTARBORN "+s+"\n");sendStatus(1,b);}
 private String shell(String cmd)throws Exception{
   try(ParcelFileDescriptor f=getUiAutomation().executeShellCommand(cmd);InputStream in=new ParcelFileDescriptor.AutoCloseInputStream(f)){
     ByteArrayOutputStream out=new ByteArrayOutputStream();byte[] b=new byte[2048];int n;while((n=in.read(b))!=-1)out.write(b,0,n);return out.toString("UTF-8");
   }
 }
 private boolean dismissLauncher(AccessibilityNodeInfo root){
   if(root==null||root.getPackageName()==null||!"android".contentEquals(root.getPackageName()))return false;
   boolean exact=false;
   for(AccessibilityNodeInfo n:root.findAccessibilityNodeInfosByText("Pixel Launcher isn't responding"))
     if(n.getText()!=null&&"Pixel Launcher isn't responding".contentEquals(n.getText()))exact=true;
   if(!exact)return false;
   for(AccessibilityNodeInfo item:root.findAccessibilityNodeInfosByText("Close app"))
     if(item.getText()!=null&&"Close app".contentEquals(item.getText()))
       for(AccessibilityNodeInfo n=item;n!=null;n=n.getParent())if(n.isClickable()&&n.performAction(AccessibilityNodeInfo.ACTION_CLICK)){progress("dismissed exact unrelated launcher ANR on disposable emulator");return true;}
   throw new AssertionError("Unrelated system launcher ANR couldn't close");
 }
 private ArrayList<AccessibilityNodeInfo> collect(AccessibilityNodeInfo root){
   ArrayList<AccessibilityNodeInfo> out=new ArrayList<>();ArrayDeque<AccessibilityNodeInfo> q=new ArrayDeque<>();q.add(root);
   while(!q.isEmpty()&&out.size()<700){AccessibilityNodeInfo n=q.removeFirst();out.add(n);
     for(int i=0;i<n.getChildCount()&&q.size()+out.size()<700;i++){AccessibilityNodeInfo child=n.getChild(i);if(child!=null)q.add(child);}}
   return out;
 }
 private AccessibilityNodeInfo label(AccessibilityNodeInfo root,String text){
   for(AccessibilityNodeInfo n:root.findAccessibilityNodeInfosByText(text))
     if(n.getText()!=null&&text.equalsIgnoreCase(n.getText().toString())&&n.isVisibleToUser())return n;
   return null;
 }
 private static final class HP {
    final AccessibilityNodeInfo field;final Rect bounds;final String value;
    HP(AccessibilityNodeInfo f,Rect b,String v){field=f;bounds=b;value=v;}
 }
 private HP currentHP(AccessibilityNodeInfo root){
   AccessibilityNodeInfo hp=label(root,"HP"), max=label(root,"MAX");
   if(hp==null||max==null)return null;
   Rect h=new Rect(),m=new Rect();hp.getBoundsInScreen(h);max.getBoundsInScreen(m);
   int cx=h.centerX();HP best=null;int distance=Integer.MAX_VALUE;
   for(AccessibilityNodeInfo n:collect(root)){
     if(n.getClassName()==null||!"android.widget.EditText".contentEquals(n.getClassName())||!n.isVisibleToUser()||n.getText()==null)continue;
     String t=n.getText().toString();Rect b=new Rect();n.getBoundsInScreen(b);
     if(!t.matches("[0-9]+")||b.top<h.bottom-3||b.top>h.bottom+55||b.centerX()>=m.centerX())continue;
     int d=Math.abs(b.centerX()-cx);if(d<distance){distance=d;best=new HP(n,b,t);}
   }
   return best;
 }
 private HP ready(String wanted,String stage)throws Exception{
   long end=SystemClock.elapsedRealtime()+60000;
   while(SystemClock.elapsedRealtime()<end){
     AccessibilityNodeInfo root=getUiAutomation().getRootInActiveWindow();
     if(dismissLauncher(root)){Thread.sleep(500);continue;}
     if(root!=null&&root.getPackageName()!=null&&APP.contentEquals(root.getPackageName())){
       AccessibilityNodeInfo map=label(root,"RETRIEVE MAP");
       HP hp=currentHP(root);
       if(map!=null&&hp!=null&&(wanted==null||wanted.equals(hp.value))){
         progress(stage+" actual visible tabletop Retrieve Map and HP="+hp.value+" bounds="+hp.bounds);return hp;
       }
     }
     Thread.sleep(500);
   }
   throw new AssertionError(stage+" actual visible tabletop/current HP did not reach expected value "+wanted);
 }
 private void capture(String name)throws Exception{
   Bitmap b=getUiAutomation().takeScreenshot();require(b!=null,"actual screenshot unavailable");
   try(FileOutputStream out=new FileOutputStream(new File(getTargetContext().getExternalFilesDir(null),name+".png"))){require(b.compress(Bitmap.CompressFormat.PNG,100,out),"screenshot write");}b.recycle();
 }
 private void assertOffline()throws Exception{
   String v=shell("dumpsys connectivity");
   require(v.matches("(?s).*Active default network:\\s*(?:none|null).*"),"offline route missing");
   require(shell("settings get global airplane_mode_on").trim().equals("1"),"airplane off");
 }
 @Override public void onStart(){Bundle result=new Bundle();try {
   assertOffline();
   String launch=shell("am start -W -n "+APP+"/.MainActivity");progress(launch.trim());require(launch.contains("Status: ok"),"launch failed");
   Thread.sleep(2500);try{capture("early");}catch(Exception ignored){}
   HP before=ready(null,"official launch");
   require(!"7".equals(before.value),"unexpected seeded state");capture("before");
   Bundle value=new Bundle();value.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,"7");
   boolean set=before.field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT,value);
   if(!set){
     // Actual visible HP coordinate, derived solely from current app UI.
     shell("input tap "+before.bounds.centerX()+" "+before.bounds.centerY());shell("input keyevent KEYCODE_MOVE_END");
     for(int i=0;i<before.value.length();i++)shell("input keyevent KEYCODE_DEL");
     shell("input keyevent KEYCODE_MOVE_END");shell("input text 7");
   }
   ready("7","local current HP synthetic write");capture("written");
   shell("am force-stop "+APP);
   String again=shell("am start -W -n "+APP+"/.MainActivity");require(again.contains("Status: ok"),"cold reopen failed");
   ready("7","cold process reopen retained core stat");
   capture("retained");assertOffline();
   progress("PASS actual official Starborn offline local HP persistence, no account or service action");
   result.putString("stream","\nPASS STARBORN OFFICIAL\n");finish(Activity.RESULT_OK,result);
 }catch(Throwable t){try{capture("failure");}catch(Exception ignored){}StringWriter sw=new StringWriter();t.printStackTrace(new PrintWriter(sw));result.putString("stream","\nFAIL STARBORN "+sw+"\n");finish(Activity.RESULT_CANCELED,result);}}
}
JAVA
  javac -source 8 -target 8 -classpath "$jar" -d "$temp/classes" "$temp/Acceptance.java"
  (cd "$temp/classes"&&jar cf "$temp/classes.jar" .)
  "$tools/d8" --min-api 26 --lib "$jar" --output "$temp/dex" "$temp/classes.jar"
  "$tools/aapt2" link -o "$temp/raw.apk" --manifest "$temp/AndroidManifest.xml" -I "$jar"
  (cd "$temp/dex"&&zip -q "$temp/raw.apk" classes.dex)
  "$tools/zipalign" -f -p 4 "$temp/raw.apk" "$temp/aligned.apk"
  # Generated disposable test-only signer; no real app key and no signing of Starborn.
  keytool -genkeypair -alias fixture -keyalg RSA -keysize 2048 -validity 2 -dname "CN=Disposable local UI test" -keystore "$temp/disposable.jks" -storepass android -keypass android >/dev/null 2>&1
  "$tools/apksigner" sign --ks "$temp/disposable.jks" --ks-key-alias fixture --ks-pass pass:android --key-pass pass:android --out "$out" "$temp/aligned.apk"
  exit
fi
test "$mode" = run; test "${RUNNER_ENVIRONMENT:-}" = github-hosted
serial=$(adb get-serialno|tr -d '\r');[[ "$serial" == emulator-* ]]
test "$(adb shell getprop ro.kernel.qemu|tr -d '\r')" = 1
api=$(adb shell getprop ro.build.version.sdk|tr -d '\r');cap="$RUNNER_TEMP/starborn-proof/api-$api";mkdir -p "$cap"
abis=$(adb shell getprop ro.product.cpu.abilist|tr -d '\r');bridge=$(adb shell getprop ro.dalvik.vm.native.bridge|tr -d '\r')
echo "Exact official native ABI $abis bridge $bridge";[[ ",$abis," == *,arm64-v8a,* ]] && [[ -n "$bridge" && "$bridge" != 0 ]]
stable=0
for i in {1..35};do
 adb shell cmd connectivity airplane-mode enable >/dev/null 2>&1 || true;adb shell svc wifi disable >/dev/null 2>&1 || true;adb shell svc data disable >/dev/null 2>&1 || true
 airplane=$(adb shell settings get global airplane_mode_on|tr -d '\r' || true);wifi=$(adb shell settings get global wifi_on|tr -d '\r' || true)
 adb shell dumpsys connectivity >"$cap/connectivity.txt" 2>&1||true
 if [ "$airplane" = 1 ]&&[ "$wifi" = 0 ]&&grep -Eiq 'Active default network: (none|null)' "$cap/connectivity.txt";then stable=$((stable+1));[ "$stable" -ge 2 ]&&break;else stable=0;fi;sleep 2
done
test "$stable" -ge 2||{ echo 'Offline isolation unconfirmed';exit 1;}
adb shell settings put system accelerometer_rotation 0
adb shell settings put system user_rotation 1
adb shell wm size 1280x800
adb shell wm density 160
adb shell am force-stop com.google.android.apps.nexuslauncher || true
if adb shell pm list packages "$pkg"|grep -Fxq "package:$pkg";then echo 'Refuse preexisting install';exit 1;fi
adb install "$RUNNER_TEMP/official.apk"|tee "$cap/install.txt"
grep -x Success "$cap/install.txt"
adb shell dumpsys package "$pkg"|grep 'primaryCpuAbi=arm64-v8a'
adb install "$RUNNER_TEMP/fixture.apk"
first=$(adb shell dumpsys package "$pkg"|sed -n 's/^[[:space:]]*firstInstallTime=//p'|head -1|tr -d '\r');test -n "$first"
set +e
timeout --kill-after=15s 180s adb shell am instrument -w "$fixturepkg/.Acceptance"|tee "$cap/automation.txt"
set -e
# Capture evidence if the host/device is still present; don't suppress failure.
for f in early before written retained failure;do timeout 15s adb pull "/sdcard/Android/data/$fixturepkg/files/$f.png" "$cap/$f.png" >/dev/null 2>&1||true;done
grep -Fq 'PASS STARBORN OFFICIAL' "$cap/automation.txt";! grep -Fq 'FAIL STARBORN' "$cap/automation.txt"
after=$(adb shell dumpsys package "$pkg"|sed -n 's/^[[:space:]]*firstInstallTime=//p'|head -1|tr -d '\r');test "$first" = "$after"
adb shell dumpsys connectivity >"$cap/connectivity-final.txt";grep -Ei 'Active default network: (none|null)' "$cap/connectivity-final.txt"
echo 'PASS immutable public native APK offline tabletop HP and retained firstInstallTime'
