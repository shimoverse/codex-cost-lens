#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
OUT=.build
TARGET=preview
source ./compile.sh
swiftc "${FLAGS[@]}" -D RENDER "${CORE[@]}" App.swift SyncView.swift Preview.swift "${OBJECTS[@]}" -o "$OUT/preview"
"$OUT/preview"
