#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ZSTD="${ZSTD_ROOT:-/opt/homebrew/opt/zstd}"
mkdir -p .build/cache
clang -O2 -I"$ZSTD/include" -c Read.c -o .build/PreviewRead.o
swiftc -swift-version 5 -D RENDER -module-cache-path .build/cache -import-objc-header Read.h -parse-as-library \
    Meter.swift Account.swift Plan.swift Invoice.swift App.swift Preview.swift .build/PreviewRead.o "$ZSTD/lib/libzstd.a" -o .build/preview
.build/preview
