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
sleep 6;  shot 1-app
xcrun simctl launch "$UDID" com.apple.Preferences
sleep 5;  shot 2-island-work
sleep 12; shot 3-island-rest
sleep 12; shot 4-island-next-work
kill $LOG
cat shots/log.txt
grep -q "started restart=1" shots/log.txt || { echo "ERROR: Live Activity was not restarted on leaving the app"; exit 1; }
