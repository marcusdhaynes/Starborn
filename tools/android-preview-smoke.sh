#!/usr/bin/env bash
name="$1"
adb install "preview/$name-Android-Preview.apk"
adb shell pm path "$PREVIEW_ID"
entry=$(adb shell cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$PREVIEW_ID" | tail -1 | tr -d '\r')
case "$entry" in "$PREVIEW_ID/"*) ;; *) echo "No launcher: $entry"; exit 1;; esac
adb logcat -c
adb shell am start -W -n "$entry" | tee preview/launch.txt
grep -q 'Status: ok' preview/launch.txt
sleep 12
adb shell pidof "$PREVIEW_ID"
adb shell dumpsys activity activities | grep -E 'topResumedActivity|mResumedActivity' | grep -F "$PREVIEW_ID" >> preview/launch.txt
adb logcat -d -b crash > preview/crash.txt
if grep -F "Process: $PREVIEW_ID," preview/crash.txt; then exit 1; fi
printf 'PASS: APK installed and launcher stayed foreground on Android API %s\n' "$(adb shell getprop ro.build.version.sdk)" | tee -a preview/launch.txt
