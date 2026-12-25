#!/bin/bash
# Auslieferungsfassung für echte iPhones, ohne Signatur. Signiert wird erst beim Sideloading.
set -uo pipefail
E="$RUNNER_TEMP/ergebnis"; A="$RUNNER_TEMP/HalloJens.xcarchive"
xcodebuild archive -project HalloJens.xcodeproj -scheme HalloJens -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$A" \
  CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$GITHUB_RUN_NUMBER" > "$RUNNER_TEMP/ipa.log" 2>&1
stand=$?
grep -E "error:|warning:|\*\* " "$RUNNER_TEMP/ipa.log" | sed "s#$GITHUB_WORKSPACE/##" | sort -u | head -80 | tee "$E/bau.txt"
[ $stand = 0 ] || exit 1
APP="$A/Products/Applications/HalloJens.app"
# Nichts aus der Testfassung und kein Schlüssel darf in der Auslieferung stecken.
if strings - "$APP/HalloJens" | grep -E "HJTestServer|HJPrepared|HJDark|testschluessel|AIza[0-9A-Za-z_-]{30}"; then echo "Testreste oder Schlüssel in der IPA"; exit 1; fi
mkdir -p "$RUNNER_TEMP/p/Payload" && cp -R "$APP" "$RUNNER_TEMP/p/Payload/"
(cd "$RUNNER_TEMP/p" && zip -qry -9 "$E/HalloJens.ipa" Payload)
{ plutil -p "$APP/Info.plist"; lipo -info "$APP/HalloJens"; find "$APP" -type f | sed "s#$APP/##"; ls -l "$E/HalloJens.ipa"; shasum -a 256 "$E/HalloJens.ipa" | cut -d' ' -f1; } > "$E/paket.txt"
