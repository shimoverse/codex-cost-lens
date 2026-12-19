#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
OUT=.build
TARGET=preview
source ./compile.sh
if [[ "${COST_LENS_ANALYTICS:-false}" == true ]]; then FLAGS+=(-D FIREBASE_ANALYTICS); fi
swift -module-cache-path "$CACHE" packaging/Artwork.swift "$OUT/preview-art" --dmg
# Give the preview its own bundle identity and the actual release version.
cp Info.plist "$OUT/preview.plist"
plutil -replace CFBundleIdentifier -string local.costlens.CodexMeter.preview "$OUT/preview.plist"
swiftc "${FLAGS[@]}" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$OUT/preview.plist" -D RENDER "${CORE[@]}" App.swift ProjectDetails.swift ResetHistoryView.swift DailyCostsView.swift DashboardTools.swift SyncView.swift SyncChoices.swift Comparison.swift ExportButton.swift Preview.swift "${OBJECTS[@]}" -o "$OUT/preview"
"$OUT/preview"
