#!/bin/bash
set -uo pipefail
E="$RUNNER_TEMP/ergebnis"
"$RUNNER_TEMP/py/bin/python" TestServer/server.py > "$E/server.txt" 2>&1 &
for _ in $(seq 30); do grep -q bereit "$E/server.txt" && break; sleep 1; done
# Nur für die Tests: Verbindung zum eigenen Rechner ohne Verschlüsselung erlauben. Die IPA ist schon gebaut.
/usr/libexec/PlistBuddy -c "Add :NSAppTransportSecurity dict" -c "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true" HalloJens/Info.plist
ID=$(xcrun simctl list devices available -j | python3 -c "
import json,re,sys
d=json.load(sys.stdin)['devices']
rt=max((k for k in d if re.search(r'SimRuntime\.iOS-[0-9-]+\$',k) and d[k]), key=lambda k:[int(x) for x in k.split('iOS-')[1].split('-')])
n={x['name']:x['udid'] for x in d[rt]}
print(next((n[k] for k in ('iPhone 17','iPhone 18','iPhone 16') if k in n), next(v for k,v in n.items() if 'iPhone' in k)))")
xcrun simctl boot "$ID"; xcrun simctl bootstatus "$ID" -b | tail -1
xcodebuild build-for-testing -project HalloJens.xcodeproj -scheme HalloJens -destination "id=$ID" \
  -derivedDataPath "$RUNNER_TEMP/dd" > "$RUNNER_TEMP/testbau.log" 2>&1 || {
  grep -E "error:" "$RUNNER_TEMP/testbau.log" | sed "s#$GITHUB_WORKSPACE/##" | sort -u | tee "$E/tests.txt"; exit 1; }
xcrun simctl install "$ID" "$RUNNER_TEMP/dd/Build/Products/Debug-iphonesimulator/HalloJens.app"
xcrun simctl privacy "$ID" grant microphone de.saager.hallojens
# Ein frisch gestarteter Simulator ist erst einmal mit sich selbst beschäftigt.
for _ in $(seq 18); do L=$(sysctl -n vm.loadavg | awk '{print int($2)}'); [ "$L" -lt 6 ] && break; sleep 10; done; echo "Last vor den Tests: $L"
xcodebuild test-without-building -project HalloJens.xcodeproj -scheme HalloJens -destination "id=$ID" \
  -derivedDataPath "$RUNNER_TEMP/dd" -resultBundlePath "$RUNNER_TEMP/tests.xcresult" \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -default-test-execution-time-allowance 180 > "$RUNNER_TEMP/tests.log" 2>&1
stand=$?
grep -E "error:|Test Case.*(passed|failed|skipped)|skipped|HJ-TON|Executed|\*\* |Nicht eingetreten|^[0-9:.]+  " "$RUNNER_TEMP/tests.log" | sed "s#$GITHUB_WORKSPACE/##" | tee "$E/tests.txt" | tail -80
# Folgt die App dem Dunkelmodus des iPhones?
APP="$RUNNER_TEMP/dd/Build/Products/Debug-iphonesimulator/HalloJens.app"
xcrun simctl install "$ID" "$APP"; xcrun simctl ui "$ID" appearance dark
xcrun simctl launch "$ID" de.saager.hallojens -HJReset -HJPrepared -HJTestServer ws://localhost:8765/ui > /dev/null; sleep 12
mkdir -p "$E/bilder"; xcrun simctl io "$ID" screenshot "$E/bilder/21-system-dunkel.png" > /dev/null 2>&1
xcrun xcresulttool export attachments --path "$RUNNER_TEMP/tests.xcresult" --output-path "$RUNNER_TEMP/bilder" > /dev/null 2>&1
mkdir -p "$E/bilder"
python3 - "$RUNNER_TEMP/bilder" "$E/bilder" <<'P'
import json,sys,shutil,os,re,subprocess
q,z=sys.argv[1:]
try: m=json.load(open(q+'/manifest.json'))
except Exception as e: sys.exit(print('keine Bilder',e))
for t in m:
    for a in t['attachments']:
        n=re.sub(r'_\d+_[0-9A-F-]{36}','',a['suggestedHumanReadableName'])
        if n[:2].isdigit() or a.get('isAssociatedWithFailure'):
            shutil.copy(os.path.join(q,a['exportedFileName']),os.path.join(z,n))
P
find "$E/bilder" -type f \( -name '*.mp4' -o -name '*.mov' \) -delete
for b in "$E/bilder"/*.png; do sips -Z 1400 "$b" > /dev/null 2>&1; done
exit $stand
