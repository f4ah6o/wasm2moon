#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="${1:-/tmp/zstd_pure}"
ZSTD_SRC="${ZSTD_SRC:-/tmp/w2m_builds/zstd}"

if [ ! -d "$ZSTD_SRC/lib" ]; then
  mkdir -p "$(dirname "$ZSTD_SRC")"
  git clone --depth 1 https://github.com/facebook/zstd.git "$ZSTD_SRC"
fi

CLANG_RES="$(clang -print-resource-dir)"
WASM_OUT="$OUT_DIR/zstd.wasm"
mkdir -p "$OUT_DIR"

clang --target=wasm32-wasi --sysroot=/usr \
  -nostdinc -isystem "$CLANG_RES/include" -isystem /usr/include/wasm32-wasi \
  -mexec-model=reactor -Os -ffunction-sections -fdata-sections \
  -DZSTD_LEGACY_SUPPORT=0 -DZSTD_DISABLE_ASM=1 -DZSTD_LIB_DICTBUILDER=0 \
  -I"$ZSTD_SRC/lib" -I"$ZSTD_SRC/lib/common" \
  -Wl,--gc-sections \
  "$ZSTD_SRC"/lib/common/*.c \
  "$ZSTD_SRC"/lib/compress/*.c \
  "$ZSTD_SRC"/lib/decompress/*.c \
  "$SCRIPT_DIR/zstd_shim.c" \
  -o "$WASM_OUT"

(cd "$REPO_ROOT" && moon build --target native cmd/main)
"$REPO_ROOT/_build/native/debug/build/cmd/main/main.exe" \
  "$WASM_OUT" "$OUT_DIR" --inline-data --mod-name zstd_pure

cp -r "$SCRIPT_DIR/zstd" "$OUT_DIR/" && mv "$OUT_DIR/zstd/moon.pkg.template" "$OUT_DIR/zstd/moon.pkg"
(cd "$OUT_DIR" && moon check --deny-warn && moon test --target all)
