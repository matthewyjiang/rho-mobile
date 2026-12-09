#!/usr/bin/env bash
# Shoots the app's mockups (apple/Rho/Sources/Mockups) in the Simulator:
# each one in light and dark, at the default text size and at an
# accessibility size, as NN-screen-variant-light|dark[-ax].png.
#
#   scripts/shoot-mockups.sh <out dir> [name-prefix ...]
#
# DERIVED=<dir> keeps the build there, so a second run builds less.
# JOBS=<n> caps xcodebuild's parallel jobs.
# SIZES="large accessibility-large ..." picks the text sizes, as simctl
# names them (`xcrun simctl ui <device> content_size`): large is the
# default, unsuffixed, accessibility-large -ax, any other -<size>.
#
# Builds the Debug app, which holds the mockups, against the RhoMobileCore
# package scripts/build-xcframework.sh wrote. Needs Xcode and the
# iPhone 17 simulator.
set -euo pipefail

out=${1:?usage: $0 <out dir> [name-prefix ...]}
shift
prefixes=("$@")
mkdir -p "$out"
out=$(cd "$out" && pwd)

cd "$(dirname "$0")/.."

device=${DEVICE:-iPhone 17}
os=${OS:-26.5}
derived=${DERIVED:-$(mktemp -d)}
log=$(mktemp)
cleanup() {
  [[ -n ${DERIVED:-} ]] || rm -rf "$derived"
  rm -f "$log"
  if [[ -n ${udid:-} ]]; then
    xcrun simctl ui "$udid" content_size large 2>/dev/null || true
    xcrun simctl ui "$udid" appearance light 2>/dev/null || true
  fi
}
trap cleanup EXIT

udid=$(xcrun simctl list devices "iOS $os" -j |
  DEVICE=$device python3 -c "import json, os, sys
d = json.load(sys.stdin)['devices']
print(next((x['udid'] for r in d.values() for x in r if x['name'] == os.environ['DEVICE']), ''))")
[[ -n $udid ]] || { echo "no $device simulator on iOS $os" >&2; exit 1; }
boot() {
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
  # A clean status bar: 9:41, full battery and signal.
  xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 \
    --cellularBars 4 --wifiBars 3 --dataNetwork wifi
}
# From a fresh boot: a permission prompt an earlier run left up would cover
# every shot.
xcrun simctl shutdown "$udid" 2>/dev/null || true
boot

xcodebuild build -project apple/Rho.xcodeproj -scheme Rho -configuration Debug ${JOBS:+-jobs "$JOBS"} \
  -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$derived" >"$log" 2>&1 ||
  { grep -E 'error' "$log" | head -20; cp "$log" "$out/build.log"; echo "build failed: $out/build.log" >&2; exit 1; }
app=$derived/Build/Products/Debug-iphonesimulator/rho.app
# Local.xcconfig may set its prefix.
bundle=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
# A fresh install, so notifications are undecided and iOS asks for them.
reinstall() {
  xcrun simctl uninstall "$udid" "$bundle" 2>/dev/null || true
  xcrun simctl install "$udid" "$app"
}
reinstall

names=$(grep -oE 'Mockup\(id: "[^"]+"' apple/Rho/Sources/Mockups/Mockup.swift | cut -d'"' -f2)

shoot() {
  local name=$1 appearance=$2 size=$3 suffix=$4
  xcrun simctl ui "$udid" appearance "$appearance"
  xcrun simctl ui "$udid" content_size "$size"
  xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  # The permission prompt shows only while notifications are undecided.
  if [[ $name == 08-permission ]]; then reinstall; fi
  xcrun simctl launch "$udid" "$bundle" -mockup "$name" >/dev/null
  # Pushes, sheets, the keyboard and their animations settle.
  sleep "${SETTLE:-3}"
  [[ $(xcrun simctl spawn "$udid" launchctl list) == *"UIKitApplication:$bundle"* ]] ||
    { echo "$name: the app isn't running (no such mockup?)" >&2; exit 1; }
  xcrun simctl io "$udid" screenshot --type=png "$out/$name-$appearance$suffix.png" >/dev/null 2>&1
}

for name in $names; do
  if ((${#prefixes[@]})); then
    match=0
    for prefix in "${prefixes[@]}"; do [[ $name == "$prefix"* ]] && match=1; done
    ((match)) || continue
  fi
  for appearance in light dark; do
    for size in ${SIZES:-large accessibility-large}; do
      case $size in
        large) suffix="" ;;
        accessibility-large) suffix="-ax" ;;
        *) suffix="-$size" ;;
      esac
      shoot "$name" "$appearance" "$size" "$suffix"
    done
  done
  # iOS keeps the prompt up, over every app, until it is answered or the
  # device restarts.
  if [[ $name == 08-permission ]]; then
    xcrun simctl shutdown "$udid"
    boot
    reinstall
  fi
  echo "$name"
done

