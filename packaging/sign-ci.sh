#!/bin/bash
# For disposable GitHub-hosted macOS runners only. Never touch a user's login keychain.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${LENS_RUNNER:-}" == github-hosted ]] || exit 2
for var in DEVELOPER_ID_P12_BASE64 DEVELOPER_ID_P12_PASSWORD APPLE_KEY_BASE64 APPLE_KEY_ID APPLE_ISSUER_ID; do
    if [[ -z "${!var:-}" ]]; then
        echo "::error::Missing $var. No release will be published." >&2
        exit 1
    fi
done
umask 077
work="$(mktemp -d "$RUNNER_TEMP/signing.XXXXXXXX")"
export SIGN_KEYCHAIN="$work/release.keychain-db"
export APPLE_KEY_PATH="$work/notary.p8"
cleanup() {
    security delete-keychain "$SIGN_KEYCHAIN" >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT
printf '%s' "$DEVELOPER_ID_P12_BASE64" | base64 -D > "$work/identity.p12"
printf '%s' "$APPLE_KEY_BASE64" | base64 -D > "$APPLE_KEY_PATH"
unset DEVELOPER_ID_P12_BASE64 APPLE_KEY_BASE64
pass="$(openssl rand -hex 32)"
security create-keychain -p "$pass" "$SIGN_KEYCHAIN"
security set-keychain-settings -lut 3600 "$SIGN_KEYCHAIN"
security unlock-keychain -p "$pass" "$SIGN_KEYCHAIN"
security import "$work/identity.p12" -P "$DEVELOPER_ID_P12_PASSWORD" -k "$SIGN_KEYCHAIN" -T /usr/bin/codesign >/dev/null
unset DEVELOPER_ID_P12_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$SIGN_KEYCHAIN" >/dev/null
unset pass
SIGN_ID="$(security find-identity -v -p codesigning "$SIGN_KEYCHAIN" | awk '/"Developer ID Application:/{print $2}')"
[[ "$SIGN_ID" =~ ^[0-9A-Fa-f]{40}$ ]] || { echo 'Expected one Developer ID Application identity.' >&2; exit 1; }
export SIGN_ID
umask 022
bash packaging/package.sh release
mkdir "$RUNNER_TEMP/verified"
cp .build/dist/Cost-Lens.dmg{,.sha256} "$RUNNER_TEMP/verified/"
