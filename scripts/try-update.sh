#!/bin/zsh
# Try a real update from start to finish with a test copy of Pulse.
# Usage: scripts/try-update.sh <empty folder>
# The copy has its own name, a feed on this Mac and a key made for this run, so
# the real Pulse, its settings and the real signing key are never touched.
set -e
cd "${0:A:h}/.."
OUT="${1:?folder}"; PORT=47831; ID=com.mojo.pulse.updatetrial
mkdir -p "$OUT/feed" "$OUT/app" "$OUT/old" "$OUT/new"; OUT="${OUT:A}"
swift build 2>&1 | grep -E "error" && exit 1
BIN="$(swift build --show-bin-path)"; SP=.build/artifacts/sparkle/Sparkle/bin
cat > "$OUT/key.swift" <<'S'
import CryptoKit; import Foundation
let k = Curve25519.Signing.PrivateKey(); try! k.rawRepresentation.base64EncodedString().write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8); print(k.publicKey.rawRepresentation.base64EncodedString())
S
PUB="$(swift "$OUT/key.swift" "$OUT/key.txt")"
make_app() { # folder version build
  local A="$1/PulseTrial.app/Contents" P="/usr/libexec/PlistBuddy"
  mkdir -p "$A/MacOS" "$A/Frameworks" "$A/Resources"; cp "$BIN/MojoPulse" "$A/MacOS/"; cp Info.plist "$A/"; cp -R "$BIN/Sparkle.framework" "$A/Frameworks/"
  $P -c "Set :CFBundleIdentifier $ID" -c "Set :CFBundleName PulseTrial" -c "Set :CFBundleShortVersionString $2" -c "Set :CFBundleVersion $3" \
     -c "Set :SUFeedURL http://127.0.0.1:$PORT/appcast.xml" -c "Set :SUPublicEDKey $PUB" -c "Add :PulseUpdateTrial string $OUT" \
     -c "Add :NSAppTransportSecurity dict" -c "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true" -c "Delete :NSServices" -c "Delete :CFBundleDocumentTypes" "$A/Info.plist" 2>/dev/null || true
  install_name_tool -add_rpath @executable_path/../Frameworks "$A/MacOS/MojoPulse" 2>/dev/null || true
  codesign -f -s - --deep "$1/PulseTrial.app" 2>/dev/null
}
make_app "$OUT/old" 2.1.0 900 & make_app "$OUT/new" 2.2.0 901 & wait
hdiutil create -volname PulseTrial -srcfolder "$OUT/new" -ov -format UDZO "$OUT/feed/PulseTrial-2.2.0.dmg" >/dev/null
print -r -- $'## What is new\n\n- **Pulse tells you** about its own updates.\n- Small fixes.' > "$OUT/feed/PulseTrial-2.2.0.md"
$SP/generate_appcast --ed-key-file "$OUT/key.txt" --embed-release-notes --download-url-prefix "http://127.0.0.1:$PORT/" "$OUT/feed" >/dev/null
cp "$OUT/feed/appcast.xml" "$OUT/good.xml"
print "ready: $OUT"
