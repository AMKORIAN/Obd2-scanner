#!/bin/bash
# Builds screenshots of the app on a simulator. Usage: shots.sh <app path> <out dir>
set -u
APP=$1; OUT=$2; ID=app.klugerdrive.ios; mkdir -p "$OUT"
RT=$(xcrun simctl list runtimes | grep -oE "com.apple.CoreSimulator.SimRuntime.iOS-[0-9-]+" | tail -1)
DEV=$(xcrun simctl create shots "iPhone 17 Pro" "$RT" 2>/dev/null || xcrun simctl create shots "iPhone 16 Pro" "$RT"); echo "$RT"
xcrun simctl boot "$DEV"; xcrun simctl bootstatus "$DEV" >/dev/null
xcrun simctl install "$DEV" "$APP"
for p in location contacts calendar microphone media-library; do xcrun simctl privacy "$DEV" grant $p $ID || true; done
xcrun simctl location "$DEV" set -33.8737,151.2069
shot() { # name wait args...
  local n=$1 w=$2; shift 2
  xcrun simctl terminate "$DEV" $ID 2>/dev/null
  xcrun simctl launch "$DEV" $ID "$@" >/dev/null; sleep "$w"
  xcrun simctl io "$DEV" screenshot "$OUT/$n.png" >/dev/null 2>&1 || echo "no shot $n"
  xcrun simctl spawn "$DEV" launchctl list | grep -q $ID || echo "CRASHED on $n"
}
source "$(dirname "$0")/shotlist.sh"
ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -i kluger && cp ~/Library/Logs/DiagnosticReports/Kluger* "$OUT"/ || true
