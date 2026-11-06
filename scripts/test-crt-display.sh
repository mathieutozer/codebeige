#!/bin/bash
# Run in a macOS GUI session with a Metal device. Can test the exact shader
# resource bundle inside a built app: CRT_SHADER_BUNDLE=/path/BeigeKit.bundle.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
temporary=$(mktemp -d "${TMPDIR:-/tmp}/codebeige-crt-test.XXXXXX")
trap 'rm -rf "$temporary"' EXIT
app="$temporary/CRTProbe.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.tozer.codebeige.crt-probe</string>
<key>CFBundleExecutable</key><string>Probe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
if [[ -z "${CRT_SHADER_BUNDLE:-}" ]]; then
  xcrun -sdk macosx metal -c "$repo/Package/BeigeKit/Sources/BeigeKit/Shaders/CRT.metal" -o "$temporary/CRT.air"
  xcrun -sdk macosx metallib "$temporary/CRT.air" -o "$app/Contents/Resources/default.metallib"
fi
xcrun swiftc -swift-version 6 \
  "$repo/Package/BeigeKit/Sources/BeigeKit/DeviceManager/CRTDisplayEffect.swift" \
  "$repo/Package/BeigeKit/Sources/BeigeKit/DeviceManager/CRTLook.swift" \
  "$repo/scripts/fixtures/CRTDisplayProbe.swift" -o "$app/Contents/MacOS/Probe"
"$app/Contents/MacOS/Probe" "${1:-$temporary/output}"
