#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="${1:-/tmp/sqlite_pure}"
SQLITE_WASM_VERSION="${SQLITE_WASM_VERSION:-3.55.0-build1}"
SQLITE_WASM="${SQLITE_WASM:-/tmp/w2m_builds/sqlite3-${SQLITE_WASM_VERSION}.wasm}"

mkdir -p "$(dirname "$SQLITE_WASM")" "$OUT_DIR"

if [ ! -f "$SQLITE_WASM" ]; then
  curl -fsSL \
    "https://unpkg.com/@sqlite.org/sqlite-wasm@${SQLITE_WASM_VERSION}/dist/sqlite3.wasm" \
    -o "$SQLITE_WASM"
fi

(cd "$REPO_ROOT" && moon build --target native cmd/main)
"$REPO_ROOT/_build/native/debug/build/cmd/main/main.exe" \
  "$SQLITE_WASM" "$OUT_DIR" --inline-data --mod-name sqlite_pure

cp -r "$SCRIPT_DIR/sqlite" "$OUT_DIR/"
mv "$OUT_DIR/sqlite/moon.pkg.template" "$OUT_DIR/sqlite/moon.pkg"

(cd "$OUT_DIR" && moon check --deny-warn && moon test --target all sqlite)
