#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -gt 1 || ( $# -eq 1 && "${1:-}" != --update-docs ) ]]; then
    echo "Usage: bash preview.sh [--update-docs]" >&2
    exit 2
fi
OUT=.build
TARGET=preview
source ./compile.sh
if [[ "${COST_LENS_ANALYTICS:-false}" == true ]]; then FLAGS+=(-D FIREBASE_ANALYTICS); fi
render_artwork "$OUT/preview-art" --dmg
# Give the preview its own bundle identity and the actual release version.
cp Info.plist "$OUT/preview.plist"
plutil -replace CFBundleIdentifier -string local.costlens.CodexMeter.preview "$OUT/preview.plist"
swiftc "${FLAGS[@]}" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$OUT/preview.plist" -D RENDER "${CORE[@]}" "${UI[@]}" Preview.swift "${OBJECTS[@]}" -o "$OUT/preview"
python3 reset-history/preview.py "$OUT/reset-sample"
"$OUT/preview"

# Publish only the public sample screens. Leave experiments and local files alone.
if [[ "${1:-}" == --update-docs ]]; then
    for name in app-icon activity chat-search chat-text community comparison daily-costs daily-dark \
        daily-messages daily-models effort enter-code google-connected google hermes-local hermes \
        icloud install linked menu-bar onboarding openclaw pricing project-chats-dark project-chats \
        projects reset-history reset-history-dark rolling setup sync; do
        cp "$OUT/$name.png" "docs/$name.png"
    done
    cp "$OUT/panel.png" docs/menu.png
    cp "$OUT/panel-dark.png" docs/menu-dark.png
    python3 tests/check_docs.py
fi
