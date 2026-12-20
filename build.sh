#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
OUT="${1:-.build}"
APP="$OUT/Cost Lens.app"
TARGET=app
source ./compile.sh
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/cost-lens"
cp Info.plist "$APP/Contents/"
mkdir -p "$APP/Contents/Resources/en.lproj"
cp packaging/InfoPlist.strings "$APP/Contents/Resources/en.lproj/"
if [[ -n "${COST_LENS_FIREBASE_PLIST:-}" ]]; then
    python3 packaging/client.py "$APP" install
    cp packaging/google/SignIn{Light,Dark}.png "$APP/Contents/Resources/"
    if [[ "${COST_LENS_ANALYTICS:-false}" == true ]]; then
        source packaging/analytics.sh
    elif [[ -e "$APP/Contents/Resources/Firebase-NOTICES.txt" ]]; then
        echo "Use a clean output folder to build without Analytics." >&2
        exit 1
    fi
elif [[ -f "$APP/Contents/Resources/GoogleService-Info.plist" ]]; then
    echo "Use a clean output folder to build without Firebase." >&2
    exit 1
else
    plutil -replace CFBundleIdentifier -string local.costlens.CodexMeter.community "$APP/Contents/Info.plist"
fi
render_artwork "$OUT/art" --dmg
iconutil -c icns "$OUT/art/CostLens.iconset" -o "$APP/Contents/Resources/CostLens.icns"
cp LICENSE "$APP/Contents/Resources/CostLens-LICENSE.txt"
cp "$ZSTD/LICENSE" "$APP/Contents/Resources/Zstandard-LICENSE.txt"
cp "$OPENSSL/LICENSE.txt" "$APP/Contents/Resources/OpenSSL-LICENSE.txt"
cp hermes/cost-lens/{__init__.py,plugin.yaml} "$APP/Contents/Resources/cost-lens/"
if [[ "${COST_LENS_ICLOUD_DEVICE_CHECK:-false}" == true ]]; then
    FLAGS+=(-D ICLOUD_DEVICE_CHECK)
    UI+=(packaging/ICloudCheck.swift)
fi
swiftc "${FLAGS[@]}" -O "${CORE[@]}" "${UI[@]}" "${OBJECTS[@]}" -o "$APP/Contents/MacOS/CostLens"
codesign --force --sign - "$APP"
codesign --verify --strict --deep "$APP"
