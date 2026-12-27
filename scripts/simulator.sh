#!/bin/bash
# Runs the keyboard tests on an iPad simulator that has Saywell's keyboard turned on.
# Give it the names of tests to run only those.
set -euo pipefail
keyboard=io.github.franklind10.saywell.keyboard
say() { echo "== $(date +%T) $*"; }
udid=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    version = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not version: continue
    for d in devices:
        if "iPad" in d["name"]:
            found.append(((int(version[1]), int(version[2])), "11-inch" in d["name"], d["name"], d["udid"]))
found.sort()
print(found[-1][3]) if found else sys.exit("no iPad simulator")
print(found[-1][2], found[-1][0], file=sys.stderr)')
inside() { xcrun simctl spawn "$udid" "$@"; }

say "Building"
status=0
xcodebuild build-for-testing -project Saywell.xcodeproj -scheme Saywell -destination "id=$udid" \
  -derivedDataPath build CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO > build.log 2>&1 || status=$?
if [ $status -ne 0 ]; then
  grep -E "error:|BUILD (SUCCEEDED|FAILED)" build.log | sort -u | cut -c1-300 || true
  exit $status
fi

# Started only now: these Macs are too small to build and run a simulator at the same time.
say "Starting the iPad"
# Without this the Mac's keyboard counts as one plugged into the iPad, and none shows on screen.
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
defaults write com.apple.iphonesimulator DevicePreferences -dict-add "$udid" '{ ConnectHardwareKeyboard = 0; }'
xcrun simctl bootstatus "$udid" -b | tail -1

say "Turning Saywell's keyboard on"
# iOS only keeps a keyboard in its list when the app that brings it is there.
xcrun simctl install "$udid" build/Build/Products/Debug-iphonesimulator/Saywell.app
inside defaults write -g AppleKeyboards -array "$keyboard" "en_US@sw=QWERTY;hw=Automatic"
inside defaults write -g AppleKeyboardsExpanded -int 1
prefer() { inside defaults write com.apple.keyboard.preferences "$@"; }
prefer KeyboardLastUsed -string "$keyboard"
prefer KeyboardLastUsedForLanguage -dict-add en_US "$keyboard" ASCIICapable "$keyboard"
prefer AutomaticMinimizationEnabled -bool false
prefer HardwareKeyboardLastSeen -bool false
# The tips that cover a keyboard the first time it shows.
for tip in DidShowContinuousPathIntroduction DidShowGestureKeyboardIntroduction KeyboardDidShowProductivityTutorial; do
  prefer "$tip" -bool true
  inside defaults write -g "$tip" -bool true
done
# iOS reads the list of keyboards when it starts.
xcrun simctl shutdown "$udid"
xcrun simctl bootstatus "$udid" -b | tail -1

say "Testing"
rm -rf Tests.xcresult
only=()
for name in "$@"; do only+=("-only-testing:SaywellUITests/KeyboardTests/$name"); done
xcodebuild test-without-building -project Saywell.xcodeproj -scheme Saywell -destination "id=$udid" \
  -derivedDataPath build -resultBundlePath Tests.xcresult -parallel-testing-enabled NO \
  ${only[@]+"${only[@]}"} > test.log 2>&1 || status=$?
grep -E "error:|Test Case.*(passed|failed)|TEST (SUCCEEDED|FAILED)" test.log | sort -u | cut -c1-300 || true

say "Collecting pictures"
mkdir -p pictures
xcrun xcresulttool export attachments --path Tests.xcresult --output-path pictures > /dev/null || true
python3 - <<'PY'
import json, os, re
listing = "pictures/manifest.json"
if os.path.exists(listing):
    for test in json.load(open(listing)):
        for a in test.get("attachments", []):
            source = os.path.join("pictures", a["exportedFileName"])
            name = a.get("suggestedHumanReadableName", "").split("_")[0]
            # GitHub refuses file names with quotes, colons and the like.
            name = re.sub(r"[^A-Za-z0-9.-]+", "-", name).strip("-")[:60]
            if not os.path.exists(source): continue
            target, n = name or "unnamed", 1
            ending = os.path.splitext(source)[1]
            while os.path.exists(os.path.join("pictures", target + ending)):
                n += 1
                target = f"{name}-{n}"
            os.rename(source, os.path.join("pictures", target + ending))
PY
if [ $status -ne 0 ]; then
  say "What the iPad knows about the keyboard"
  inside defaults read -g AppleKeyboards || true
  inside pluginkit -m -A -v -i "$keyboard" || true
  cp ~/Library/Logs/DiagnosticReports/*aywell* pictures/ 2>/dev/null && echo "It crashed: see the .ips file" || echo "No crash reports"
  perl -e 'alarm 60; exec @ARGV' xcrun simctl spawn "$udid" log show --style compact --last 10m \
    --predicate 'process == "SaywellKeyboard" OR eventMessage CONTAINS "saywell.keyboard"' 2>/dev/null | tail -400 > keyboard.log || true
fi
exit $status
