# Pure MoonBit QuickJS (`wasm2moon` example)

Transpiles upstream `bellard/quickjs` (`quickjs.c`, `libregexp.c`, `libunicode.c`, `cutils.c`, `dtoa.c`) via `clang --target=wasm32-wasi` + `wasm2moon --inline-data` into a 100% Pure MoonBit ES2023 engine with:

- `QuickJS::eval(code)` (JS evaluation + exception capture)
- `hostLog(...)` callback from JS into MoonBit
- `QuickJS::snapshot()` / `QuickJS::restore(bytes)` — sparse binary VM state snapshot & time-travel restore powered by `wasm2moon`'s `Runtime::snapshot` / `Runtime::restore`

## Build & Test (all 4 targets: `wasm`, `wasm-gc`, `js`, `native`)

Requires `clang`, `lld` (`wasm-ld`), `wasi-libc`, and `moon`.

```bash
./examples/quickjs_pure/build.sh /tmp/quickjs_pure
```

## API

```moonbit
let js = @quickjs.QuickJS::new()
let _ = js.eval("let count = 10; function inc(n) { count += n; return count; }")
let snap = js.snapshot()
let _ = js.eval("inc(100)") // "115"
let _ = js.restore(snap)
let _ = js.eval("inc(1)")   // "11"
```
