#!/bin/bash
# No automatic fallback from a release to an unnotarized build.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-}"
case "$mode" in
    release)
        if [[ "${COST_LENS_ANALYTICS:-false}" == true || "${COST_LENS_ICLOUD:-false}" == true ]]; then
            : "${COST_LENS_PROFILE:?Missing Developer ID provisioning profile}"
        fi
        : "${COST_LENS_FIREBASE_PLIST:?Missing Firebase Apple client configuration}"
        : "${SIGN_ID:?Missing Developer ID Application signing identity}"
        if [[ "$SIGN_ID" == "-" ]]; then echo "A Developer ID identity is required." >&2; exit 1; fi
        if [[ -n "${NOTARY_PROFILE:-}" ]]; then
            notary=(--keychain-profile "$NOTARY_PROFILE")
        else
            notary=(--key "${APPLE_KEY_PATH:?Missing private key path}" --key-id "${APPLE_KEY_ID:?Missing key ID}"
                    --issuer "${APPLE_ISSUER_ID:?Missing issuer ID}")
        fi
        name=Cost-Lens.dmg
        ;;
    preview) name=Cost-Lens-preview.dmg ;;
    *) echo "Usage: bash packaging/package.sh preview|release" >&2; exit 2 ;;
esac
test "$(uname -m)" = arm64 || { echo "Build on an Apple silicon Mac." >&2; exit 1; }
mkdir -p .build/dist .build/cache
stage="$(mktemp -d "$PWD/.build/pack.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export LENS_MODULE_CACHE="$PWD/.build/cache"
python3 -m venv "$stage/tools"
"$stage/tools/bin/python3" -m pip install --disable-pip-version-check --only-binary=:all: --require-hashes -q -r packaging/requirements.txt
bash build.sh "$stage"
app="$stage/Cost Lens.app"
cmp LICENSE "$app/Contents/Resources/CostLens-LICENSE.txt"
image="$stage/$name"
if [[ "$mode" == release ]]; then
    signing=(--force --sign "$SIGN_ID" --timestamp)
    if [[ "${COST_LENS_ANALYTICS:-false}" == true || "${COST_LENS_ICLOUD:-false}" == true ]]; then
        cp "$COST_LENS_PROFILE" "$app/Contents/embedded.provisionprofile"
        python3 packaging/profile.py "$app" "$SIGN_ID" "$stage/entitlements.plist"
        codesign "${signing[@]}" --options runtime --entitlements "$stage/entitlements.plist" "$app"
    else
        codesign "${signing[@]}" --options runtime "$app"
    fi
    codesign --verify --strict --deep "$app"
    codesign --verify -R='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
fi
"$stage/tools/bin/dmgbuild" -s packaging/dmg.py -D "app=$app" \
    -D "background=$stage/art/Install.png" -D "icon=$app/Contents/Resources/CostLens.icns" \
    "ChatGPT Cost Lens" "$image"
if [[ "$mode" == release ]]; then
    codesign "${signing[@]}" "$image"
    xcrun notarytool submit "$image" "${notary[@]}" --wait --timeout 35m --output-format json > "$stage/result.json"
    if [[ "$(plutil -extract status raw "$stage/result.json")" != Accepted ]]; then
        echo "Apple did not accept the submission. Check the notary log." >&2
        exit 1
    fi
    xcrun stapler staple "$image"
fi
bash packaging/verify.sh "$image" "$mode"
mv "$image" ".build/dist/$name"
(cd .build/dist && shasum -a 256 "$name" | tee "$name.sha256")
