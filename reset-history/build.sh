#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=".build/reset-history"
TARGET=quota
source ./compile.sh
swiftc -j 4 "${FLAGS[@]}" "${CORE[@]}" reset-history/Probe.swift "${OBJECTS[@]}" -o "$OUT/probe"

APP="$OUT/Cost Lens Alerts.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp reset-history/Alerts.plist "$APP/Contents/Info.plist"
render_artwork "$OUT/art"
iconutil -c icns "$OUT/art/CostLens.iconset" -o "$APP/Contents/Resources/CostLens.icns"
swiftc -swift-version 5 -parse-as-library -module-cache-path "$CACHE" Updates.swift reset-history/Alerts.swift -o "$APP/Contents/MacOS/ResetAlerts"
codesign --force --sign - "$APP"
codesign --verify --strict --deep "$APP"
