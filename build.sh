#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
OUT="${1:-.build}"
APP="$OUT/Cost Lens.app"
TARGET=app
source ./compile.sh
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/cost-lens"
cp Info.plist "$APP/Contents/"
swift -module-cache-path "$CACHE" packaging/Artwork.swift "$OUT/art" --dmg
iconutil -c icns "$OUT/art/CostLens.iconset" -o "$APP/Contents/Resources/CostLens.icns"
cp "$ZSTD/LICENSE" "$APP/Contents/Resources/Zstandard-LICENSE.txt"
cp "$OPENSSL/LICENSE.txt" "$APP/Contents/Resources/OpenSSL-LICENSE.txt"
cp hermes/cost-lens/{__init__.py,plugin.yaml} "$APP/Contents/Resources/cost-lens/"
swiftc "${FLAGS[@]}" -O "${CORE[@]}" App.swift SyncView.swift "${OBJECTS[@]}" -o "$APP/Contents/MacOS/CostLens"
codesign --force --sign - "$APP"
codesign --verify --strict --deep "$APP"
