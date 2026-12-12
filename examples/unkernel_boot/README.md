# Pure MoonBit Linux Boot Host (`examples/unkernel_boot`)

Native MoonBit host for booting `unkernel` (`unkernel.wasm`, Linux 7.x) transpiled by `wasm2moon`, with:

- **Single-Binary Linux mode**: Embed `data.bin`, `initrd.bin`, and optionally `disk.img` / `data.img` directly into the native executable via `.incbin` (`moon run tools/build_split_native -- --single-binary`).
- **Cooperative OS-thread task switcher** (`ffi.c`): Implements `unkernel_wasm_switch_to` on Linux (`x86_64`/`arm64`) and macOS (`arm64`).
- **Multi-disk `kwblk` block device** (`kwblk.mbt`): Attaches local `disk.img` (`/dev/wda`) and `data.img` (`/dev/wdb`) with write-through `pwrite`/`fsync`, or falls back to embedded in-memory images when no local file is present.
- **`AF_VSOCK` host bridge** (`vsock.mbt`): Exposes Pure MoonBit host services (`echo` port 1000, `moon-crc32` port 1001, `moon-info` port 1002).

## Building a Single-Binary Linux Executable

1. Transpile `unkernel.wasm` into a MoonBit project:

```bash
moon run cmd/main -- unkernel.wasm /tmp/linuxwasm2moon f4ah6o/linuxwasm2moon
```

2. Copy `examples/unkernel_boot/*` into `/tmp/linuxwasm2moon/cmd/boot/` (renaming `moon.pkg.template` to `moon.pkg`).

3. Link everything—including `data.bin` and `initrd.bin`—into a single standalone executable:

```bash
moon run tools/build_split_native -- /tmp/linuxwasm2moon ./moon-linux \
  --single-binary \
  --embed-initrd /path/to/initrd.bin
```

Optional flags:

- `--embed-data <path>`: Explicitly specify `data.bin` (auto-detected from `<project_dir>/data.bin` under `--single-binary`).
- `--embed-disk <path>` / `--embed-data-img <path>`: Embed `disk.img` / `data.img` as fallback in-memory `kwblk` images (overridden automatically if a local file with the same name exists in the working directory).
- `--static`: Pass `-static` to the linker on Linux to produce a fully static single binary.

Then run the binary from any directory with zero sidecar files:

```bash
./moon-linux
```
