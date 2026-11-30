#!/bin/bash
# Runs the simulator build with its drawn demo scenes and takes a screenshot of each.
set -x
APP="ios/simbuild/Build/Products/Debug-iphonesimulator/Plumb.app"
BUNDLE="com.austins47.plumb"
UDID=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
best = None
for runtime, devices in json.load(sys.stdin)['devices'].items():
    if 'iOS' not in runtime:
        continue
    for d in devices:
        if d.get('isAvailable') and d['name'].startswith('iPhone 16'):
            key = (runtime, d['name'] == 'iPhone 16')
            if best is None or key > best[0]:
                best = (key, d['udid'])
print(best[1] if best else '')
")
if [ -z "$UDID" ]; then echo "no iPhone simulator found"; xcrun simctl list devices available | head -40; exit 1; fi
xcrun simctl boot "$UDID"
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP" || exit 1
mkdir -p "$RUNNER_TEMP/shots"
shot() {
  name="$1"; wait="$2"; shift 2
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1
  xcrun simctl launch "$UDID" "$BUNDLE" "$@" || return 1
  sleep "$wait"
  xcrun simctl io "$UDID" screenshot "$RUNNER_TEMP/shots/$name.png"
  sips -Z 1400 "$RUNNER_TEMP/shots/$name.png" >/dev/null
}
shot object 7 -demo 1 -autoZoom YES
shot tapped 14 -demo 1 -autoZoom YES -demoTapX 0.68 -demoTapY 0.60
shot person 9 -demo 2 -autoZoom YES
shot similar 14 -demo 2 -autoZoom YES -demoSimilar YES
shot options 5 -demo 1 -demoSheet YES
shot editor 20 -demo 1 -demoEdit YES
xcrun simctl privacy "$UDID" grant photos-add "$BUNDLE"
shot editor-save 40 -demo 1 -demoEdit YES -demoSave YES
shot dump 40 -demo 1 -demoDump YES
shot dump-save 80 -demo 1 -demoDump YES -demoSave YES
xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1
xcrun simctl shutdown "$UDID" >/dev/null 2>&1
exit 0
