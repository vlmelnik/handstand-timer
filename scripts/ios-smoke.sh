#!/bin/bash
# Starts the timer in the simulator, leaves the app and captures the Dynamic Island in each phase.
set -uo pipefail
APP=com.vlmelnik.handstandtimer
mkdir -p shots
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" ios/build/Build/Products/Debug-iphonesimulator/HandstandTimer.app
xcrun simctl spawn "$UDID" log stream --style compact --predicate 'eventMessage CONTAINS "HSLiveActivity"' > shots/log.txt &
LOG=$!
shot() { xcrun simctl io "$UDID" screenshot "shots/$1.png" >/dev/null 2>&1; }

export SIMCTL_CHILD_HS_SMOKE_JS="(function(){var d=window.__HS_DEBUG__;d.state.guideOpen=true;d.getRoutine().forEach(function(i){i.workSec=20;i.restSec=14;});d.state.currentIndex=2;d.state.currentSet=3;d.state.totalMs=20000;d.state.remainingMs=20000;d.renderAll();document.getElementById('btn-play-pause').click();})()"
xcrun simctl launch "$UDID" "$APP"
sleep 8;  shot 1-app
xcrun simctl launch "$UDID" com.apple.Preferences
sleep 5;  shot 2-island-work
sleep 12; shot 3-island-rest
sleep 12; shot 4-island-next-work

# Second app with its own Live Activity (stands in for Spotify): checks the minimal view and who gets the main slot
OTHER=/tmp/Other.app; OID=com.vlmelnik.othertimer; PB=/usr/libexec/PlistBuddy
cp -R ios/build/Build/Products/Debug-iphonesimulator/HandstandTimer.app "$OTHER"
$PB -c "Set :CFBundleIdentifier $OID" "$OTHER/Info.plist"
$PB -c "Set :CFBundleIdentifier $OID.widget" "$OTHER/PlugIns/HandstandTimerWidget.appex/Info.plist"
codesign -f -s - "$OTHER/PlugIns/HandstandTimerWidget.appex" && codesign -f -s - "$OTHER"
xcrun simctl install "$UDID" "$OTHER"
SIMCTL_CHILD_HS_SMOKE_JS="${SIMCTL_CHILD_HS_SMOKE_JS/workSec=20/workSec=300}"
SIMCTL_CHILD_HS_SMOKE_JS="${SIMCTL_CHILD_HS_SMOKE_JS/currentIndex=2/currentIndex=0}"
SIMCTL_CHILD_HS_SMOKE_JS="${SIMCTL_CHILD_HS_SMOKE_JS//20000/290000}"
xcrun simctl launch "$UDID" "$OID"; sleep 6
xcrun simctl launch "$UDID" com.apple.Preferences; sleep 5; shot 5-other-left-last
xcrun simctl launch "$UDID" "$APP"; sleep 4
xcrun simctl launch "$UDID" com.apple.Preferences; sleep 5; shot 6-ours-left-last
kill $LOG
cat shots/log.txt
# One start per app: a restart would hand the main slot of the island to the other app
[ "$(grep -c 'HSLiveActivity started' shots/log.txt)" = 2 ] || { echo "ERROR: expected exactly 2 Live Activity starts"; exit 1; }
