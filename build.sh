#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
OUT="${1:-.build}"
APP="$OUT/Cost Lens.app"
ZSTD="${ZSTD_ROOT:-/opt/homebrew/opt/zstd}"
mkdir -p "$OUT/cache" "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/"
cp "$ZSTD/LICENSE" "$APP/Contents/Resources/Zstandard-LICENSE.txt"
clang -Wall -Wextra -Werror -O2 -I"$ZSTD/include" -c Read.c -o "$OUT/Read.o"
swiftc -swift-version 5 -O -module-cache-path "$OUT/cache" -import-objc-header Read.h -parse-as-library Meter.swift Account.swift Plan.swift Invoice.swift App.swift "$OUT/Read.o" "$ZSTD/lib/libzstd.a" -o "$APP/Contents/MacOS/CostLens"
codesign --force --sign - "$APP"
codesign --verify --strict --deep "$APP"
