#!/bin/bash
# Exercises the production transport and rules on loopback using synthetic identities.
set -euo pipefail
cd "$(dirname "$0")/../.."
SRC="$PWD/tests/firebase"
OUT="$PWD/.build/newcloud"
TOOLS="$PWD/.build/cloud-spike/tooling"
mkdir -p "$TOOLS/home"
export LENS_MODULE_CACHE="$PWD/.build/cache"
if [[ -x /opt/homebrew/opt/openjdk@21/bin/java ]]; then export PATH="/opt/homebrew/opt/openjdk@21/bin:$PATH"; fi
TARGET=firestoretest
source ./compile.sh
swiftc -D CLOUD_TEST "${FLAGS[@]}" "${CORE[@]}" "$SRC/CloudStoreTests.swift" "${OBJECTS[@]}" -o "$OUT/test"
if [[ ! -x "$TOOLS/node_modules/.bin/firebase" ]]; then
  (cd "$TOOLS"; printf '{"private":true}\n' > package.json
   npm install --ignore-scripts --no-audit --no-fund --save-exact firebase-tools@15.40.0)
fi
export HOME="$TOOLS/home" CI=1 FIREBASE_CLI_DISABLE_USAGE=1
unset FIREBASE_TOKEN GOOGLE_APPLICATION_CREDENTIALS FIREBASE_CONFIG GCLOUD_PROJECT GOOGLE_CLOUD_PROJECT
DIR="$(mktemp -d "$OUT/demo.XXXXXX")"
trap 'rm -r "$DIR"' EXIT
cp firebase/{firebase.json,firestore.rules} "$DIR"
cd "$DIR"
"$TOOLS/node_modules/.bin/firebase" emulators:exec --project demo-cost-lens --only auth,firestore '../test'
