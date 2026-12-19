# Shared compiler inputs for the app, previews and isolated tests.
ZSTD="${ZSTD_ROOT:-/opt/homebrew/opt/zstd}"
OPENSSL="${OPENSSL_ROOT:-/opt/homebrew/opt/openssl@3}"
CACHE="${LENS_MODULE_CACHE:-$OUT/cache}"
mkdir -p "$OUT" "$CACHE"
CORE=(Meter.swift Destinations.swift Updates.swift ChatMetadata.swift WorkSync.swift WorkBreakdown.swift ChatExport.swift ComparisonModel.swift DailyChart.swift DisplayNumbers.swift Account.swift Activity.swift HistoryEstimate.swift Plan.swift Navigation.swift Invoice.swift Quota.swift Hermes.swift OpenClaw.swift OpenClawGateway.swift Pairing.swift Channel.swift SyncData.swift LocalSync.swift CloudStore.swift CloudAuth.swift CloudSync.swift ProductAnalytics.swift)
FLAGS=(-swift-version 5 -module-cache-path "$CACHE" -import-objc-header Read.h -parse-as-library)
OBJECTS=("$OUT/$TARGET-Read.o" "$OUT/$TARGET-Pairing.o" "$ZSTD/lib/libzstd.a" "$OPENSSL/lib/libcrypto.a")
clang -Wall -Wextra -Werror -O2 -I"$ZSTD/include" -c Read.c -o "${OBJECTS[0]}"
clang -Wall -Wextra -Werror -O2 -I"$OPENSSL/include" -c Pairing.c -o "${OBJECTS[1]}"
