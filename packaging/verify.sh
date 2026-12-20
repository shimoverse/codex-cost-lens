#!/bin/bash
# Inspect the actual read-only delivery image without opening the app or changing settings.
set -euo pipefail
cd "$(dirname "$0")/.."
image="${1:?Specify a disk image}"
mode="${2:-release}"
[[ "$mode" == release || "$mode" == preview ]] || exit 2
hdiutil verify "$image" >/dev/null
mount="$(mktemp -d "${TMPDIR:-/tmp}/costlens.XXXXXXXX")"
mounted=false
cleanup() {
    if [[ "$mounted" == true ]]; then hdiutil detach "$mount" -quiet; fi
    rmdir "$mount"
}
trap cleanup EXIT
hdiutil attach "$image" -mountpoint "$mount" -nobrowse -readonly -quiet
mounted=true
app="$mount/Cost Lens.app"
test -f "$mount/.DS_Store"
test "$(readlink "$mount/Applications")" = /Applications
test -x "$app/Contents/MacOS/CostLens"
test -s "$app/Contents/Resources/CostLens.icns"
if [[ "$mode" == release || -n "${COST_LENS_FIREBASE_PLIST:-}" ]]; then
    python3 packaging/client.py "$app" check
    if [[ "${COST_LENS_ANALYTICS:-false}" == true ]]; then
        test -s "$app/Contents/Resources/Firebase-NOTICES.txt"
    else
        test ! -e "$app/Contents/Resources/Firebase-NOTICES.txt"
        if strings "$app/Contents/MacOS/CostLens" | grep 'FIRAnalytics' >/dev/null; then
            echo "Unexpected analytics library" >&2
            exit 1
        fi
    fi
    for style in Light Dark; do
        cmp "packaging/google/SignIn$style.png" "$app/Contents/Resources/SignIn$style.png"
    done
    if [[ "$mode" != release || ( "${COST_LENS_ANALYTICS:-false}" != true && "${COST_LENS_ICLOUD:-false}" != true ) ]]; then
        test ! -e "$app/Contents/embedded.provisionprofile"
    fi
else
    test ! -e "$app/Contents/Resources/GoogleService-Info.plist"
fi
for plugin in plugin.yaml __init__.py; do
    test -s "hermes/cost-lens/$plugin"
    cmp "hermes/cost-lens/$plugin" "$app/Contents/Resources/cost-lens/$plugin"
done
for license in Zstandard OpenSSL; do
    test -s "$app/Contents/Resources/$license-LICENSE.txt"
done
# Older updaters require the original filename. Check what Finder will show on the mounted image.
swift -e 'import Foundation
let app = CommandLine.arguments[1]
let name = "ChatGPT Cost Lens"
guard FileManager.default.displayName(atPath: app) == name || FileManager.default.displayName(atPath: app) == name + ".app",
      Bundle(path: app)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == name
else { exit(1) }' "$app"
for key in CFBundleName CFBundleShortVersionString CFBundleVersion CFBundleIdentifier LSMinimumSystemVersion; do
    value="$(/usr/libexec/PlistBuddy -c "Print :$key" "$app/Contents/Info.plist")"
    expected="$(/usr/libexec/PlistBuddy -c "Print :$key" Info.plist)"
    if [[ "$key" == CFBundleIdentifier && "$mode" == preview && -z "${COST_LENS_FIREBASE_PLIST:-}" ]]; then
        expected="$expected.community"
    fi
    test "$value" = "$expected"
    echo "$key = $value"
done
test "$(lipo -archs "$app/Contents/MacOS/CostLens")" = arm64
if otool -L "$app/Contents/MacOS/CostLens" | tail -n +2 | grep -Ev '^[[:space:]]+(/usr/lib/|/System/Library/|@rpath/libswift)'; then
    echo "Unexpected external dependency" >&2
    exit 1
fi
codesign --verify --strict --deep --verbose=2 "$app"
if [[ "$mode" == release ]]; then
    if [[ "${COST_LENS_ANALYTICS:-false}" == true || "${COST_LENS_ICLOUD:-false}" == true ]]; then
        test -s "$app/Contents/embedded.provisionprofile"
        codesign -d --entitlements - --xml "$app" 2>/dev/null | python3 -c '
import os, plistlib, sys
fields = plistlib.loads(sys.stdin.buffer.read())
app_id = fields["com.apple.application-identifier"]
assert app_id.split(".", 1)[1] == "local.costlens.CodexMeter"
assert fields["keychain-access-groups"] == [app_id]
if os.environ.get("COST_LENS_ICLOUD") == "true":
    container = "iCloud.local.costlens.CodexMeter"
    assert fields.pop("com.apple.developer.ubiquity-container-identifiers") == [container]
    assert fields.pop("com.apple.developer.icloud-container-identifiers") == [container]
    assert fields.pop("com.apple.developer.icloud-services") == ["CloudDocuments"]
    assert fields.pop("com.apple.developer.icloud-container-environment", "Production") == "Production"
assert set(fields) == {"com.apple.application-identifier", "com.apple.developer.team-identifier", "keychain-access-groups"}'
    fi
    codesign --verify --strict --verbose=2 "$image"
    codesign --verify -R='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
    xcrun stapler validate "$image"
    spctl --assess --type open --context context:primary-signature "$image"
    spctl --assess --type execute "$app"
    echo "Developer ID, notarization ticket and Gatekeeper checks passed."
else
    echo "Internal preview. No Apple notarization or distribution approval."
fi
