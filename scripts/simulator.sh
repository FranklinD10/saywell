#!/bin/bash
# Runs the keyboard tests on an iPad simulator that has Saywell's keyboard turned on.
set -euo pipefail
xcrun simctl list runtimes | grep iOS || true
udid=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    version = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not version: continue
    for d in devices:
        if "iPad" in d["name"]:
            found.append(((int(version[1]), int(version[2])), "Pro" in d["name"] or "Air" in d["name"], d["name"], d["udid"]))
found.sort()
print(found[-1][3]) if found else sys.exit("no iPad simulator")
print(found[-1][2], found[-1][0], file=sys.stderr)')
status=0
xcodebuild build-for-testing -project Saywell.xcodeproj -scheme Saywell -destination "id=$udid" \
  -derivedDataPath build CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO > build.log 2>&1 || status=$?
if [ $status -ne 0 ]; then
  grep -E "error:|BUILD (SUCCEEDED|FAILED)" build.log | sort -u | cut -c1-300 || true
  exit $status
fi
# Started only now: these Macs are too small to build and run a simulator at the same time.
xcrun simctl bootstatus "$udid" -b | tail -1
# iOS only keeps a keyboard in its list when the app that brings it is there.
xcrun simctl install "$udid" build/Build/Products/Debug-iphonesimulator/Saywell.app
xcrun simctl spawn "$udid" defaults write -g AppleKeyboards -array \
  "io.github.franklind10.saywell.keyboard" "en_US@sw=QWERTY;hw=Automatic"
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
rm -rf Tests.xcresult
xcodebuild test-without-building -project Saywell.xcodeproj -scheme Saywell -destination "id=$udid" \
  -derivedDataPath build -resultBundlePath Tests.xcresult -parallel-testing-enabled NO > test.log 2>&1 || status=$?
grep -E "error:|Test Case.*(passed|failed)|XCTAssert|TEST (SUCCEEDED|FAILED)|Didn't see" test.log | sort -u | cut -c1-300 || true
mkdir -p pictures
xcrun xcresulttool export attachments --path Tests.xcresult --output-path pictures || true
python3 - <<'PY'
import json, os
listing = "pictures/manifest.json"
if os.path.exists(listing):
    for test in json.load(open(listing)):
        for a in test.get("attachments", []):
            name = a.get("suggestedHumanReadableName", "").split("_")[0]
            source = os.path.join("pictures", a["exportedFileName"])
            if name and os.path.exists(source):
                os.rename(source, os.path.join("pictures", name + os.path.splitext(source)[1]))
PY
exit $status
