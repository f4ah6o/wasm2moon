#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="${1:-/tmp/quickjs_pure}"
QJS_SRC="${QJS_SRC:-/tmp/w2m_builds/quickjs}"

if [ ! -f "$QJS_SRC/quickjs.c" ]; then
  mkdir -p "$(dirname "$QJS_SRC")"
  git clone --depth 1 https://github.com/bellard/quickjs.git "$QJS_SRC"
fi

COMPAT_DIR="$OUT_DIR/.wasi_compat"
mkdir -p "$COMPAT_DIR"
touch "$COMPAT_DIR/setjmp.h"

CLANG_RES="$(clang -print-resource-dir)"
QJS_VER="$(tr -d '\r\n' < "$QJS_SRC/VERSION")"
WASM_OUT="$OUT_DIR/quickjs.wasm"

clang --target=wasm32-wasi --sysroot=/usr \
  -nostdinc -isystem "$CLANG_RES/include" -isystem /usr/include/wasm32-wasi -isystem "$COMPAT_DIR" \
  -mexec-model=reactor -Os -ffunction-sections -fdata-sections \
  -DCONFIG_VERSION="\"$QJS_VER\"" -D_GNU_SOURCE -D__EMSCRIPTEN__ \
  -I"$QJS_SRC" \
  -Wl,--gc-sections -Wl,--allow-undefined \
  "$QJS_SRC/quickjs.c" \
  "$QJS_SRC/libregexp.c" \
  "$QJS_SRC/libunicode.c" \
  "$QJS_SRC/cutils.c" \
  "$QJS_SRC/dtoa.c" \
  "$SCRIPT_DIR/quickjs_shim.c" \
  -o "$WASM_OUT"

(cd "$REPO_ROOT" && moon build --target native cmd/main)
"$REPO_ROOT/_build/native/debug/build/cmd/main/main.exe" \
  "$WASM_OUT" "$OUT_DIR" \
  --inline-data \
  --mod-name quickjs_pure \
  --override memcpy,memmove,memset \
  --drop-overridden

cp -r "$SCRIPT_DIR/quickjs" "$OUT_DIR/" && mv "$OUT_DIR/quickjs/moon.pkg.template" "$OUT_DIR/quickjs/moon.pkg"
(cd "$OUT_DIR" && moon check --deny-warn && moon test -p quickjs_pure/quickjs --target all)
