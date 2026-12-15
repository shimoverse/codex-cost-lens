# Sourced only for explicitly configured distributions. Pin Apple's binary SDK
# by digest. Link the static macOS libraries without advertising ID support.
sdk="$OUT/firebase-sdk"
mkdir -p "$sdk"
archive="$sdk/Firebase.zip"
if [[ -n "${COST_LENS_SDK_ZIP:-}" ]]; then
    archive="$COST_LENS_SDK_ZIP"
else
    curl --fail --location --retry 3 --silent --show-error \
        https://github.com/firebase/firebase-ios-sdk/releases/download/13.3.0/Firebase.zip -o "$archive"
fi
echo "b55d1263c8481136706eb17d447e791e5b3cc7cced99c3b4c1d55a7df4fed059  $archive" | shasum -a 256 -c - >/dev/null
unzip -oq "$archive" 'Firebase/FirebaseAnalytics/*.xcframework/macos-arm64_x86_64/*' 'Firebase/NOTICES' -d "$sdk"
cp "$sdk/Firebase/NOTICES" "$APP/Contents/Resources/Firebase-NOTICES.txt"
FLAGS+=(-D FIREBASE_ANALYTICS -Xlinker -ObjC -lsqlite3 -lz -lc++ -framework SystemConfiguration)
for lib in FirebaseAnalytics FirebaseCore FirebaseCoreInternal FirebaseInstallations FBLPromises GoogleUtilities GoogleAppMeasurement nanopb; do
    path="$sdk/Firebase/FirebaseAnalytics/$lib.xcframework/macos-arm64_x86_64"
    FLAGS+=(-F "$path" -framework "$lib")
    for privacy in "$path/$lib.framework/Resources/"*.bundle; do
        if [[ -d "$privacy" ]]; then ditto "$privacy" "$APP/Contents/Resources/$(basename "$privacy")"; fi
    done
done
