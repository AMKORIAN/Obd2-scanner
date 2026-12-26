#!/bin/bash
# Takes screenshots of the app on a simulator. Usage: shots.sh <app path> <out dir> [part] [parts]
set -u
APP=$1; OUT=$2; PART=${3:-0}; PARTS=${4:-1}; ID=app.klugerdrive.ios; mkdir -p "$OUT"
t() { local s=$1; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }
say() { echo "$(date +%T) $*"; }
RT=$(xcrun simctl list runtimes | grep -oE "com.apple.CoreSimulator.SimRuntime.iOS-18-[0-9]+" | tail -1)
DEV=$(xcrun simctl create shots "iPhone 16 Pro" "$RT"); say "$RT"
xcrun simctl boot "$DEV"; t 420 xcrun simctl bootstatus "$DEV" >/dev/null; say booted
t 120 xcrun simctl install "$DEV" "$APP"; say installed
for p in location contacts calendar microphone; do t 30 xcrun simctl privacy "$DEV" grant $p $ID || true; done
t 30 xcrun simctl location "$DEV" set -33.8737,151.2069
N=0
shot() { # name wait args...
  local n=$1 w=$2; shift 2; N=$((N+1)); [ $(( (N-1) % PARTS )) -eq "$PART" ] || return 0
  t 20 xcrun simctl terminate "$DEV" $ID 2>/dev/null
  t 150 xcrun simctl launch "$DEV" $ID "$@" >/dev/null || echo "slow launch $n"; sleep "$w"
  t 60 xcrun simctl io "$DEV" screenshot "$OUT/$n.png" >/dev/null 2>&1 || echo "no shot $n"
  t 30 xcrun simctl spawn "$DEV" launchctl list | grep -q $ID || echo "CRASHED on $n"
  say "$n"
}
# The first launch on a fresh simulator is very slow, so do it before timing anything.
t 240 xcrun simctl launch "$DEV" $ID >/dev/null; sleep 5; say warm
# SELFTEST=1 runs the app's own test instead of the screenshots.
if [ -n "${SELFTEST:-}" ]; then
  t 20 xcrun simctl terminate "$DEV" $ID
  t 150 xcrun simctl launch "$DEV" $ID -demo -selftest >/dev/null
  F="$(xcrun simctl get_app_container "$DEV" $ID data)/Documents/selftest.txt"
  for _ in $(seq 140); do sleep 8; grep -q "^DONE" "$F" 2>/dev/null && break; done
  cat "$F"; cp "$F" "$OUT"/; cp ~/Library/Logs/DiagnosticReports/Kluger* "$OUT"/ 2>/dev/null
  grep -q "^DONE" "$F" || { echo "FAIL the test did not finish"; exit 1; }
  if grep -q "^FAIL" "$F"; then exit 1; fi
  exit 0
fi
source "$(dirname "$0")/shotlist.sh"
cp ~/Library/Logs/DiagnosticReports/Kluger* "$OUT"/ 2>/dev/null || true
