#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
OUT=.build
TARGET=preview
source ./compile.sh
if [[ "${COST_LENS_ANALYTICS:-false}" == true ]]; then FLAGS+=(-D FIREBASE_ANALYTICS); fi
swift -module-cache-path "$CACHE" packaging/Artwork.swift "$OUT/preview-art" --dmg
swiftc "${FLAGS[@]}" -D RENDER "${CORE[@]}" App.swift ProjectDetails.swift SyncView.swift SyncChoices.swift Comparison.swift ExportButton.swift Preview.swift "${OBJECTS[@]}" -o "$OUT/preview"
"$OUT/preview"
