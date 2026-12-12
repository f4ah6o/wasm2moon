#!/usr/bin/env python3
"""
Split-object native builder for large wasm2moon-generated MoonBit projects
(e.g., 15,849-function unkernel-up.wasm / linuxwasm2moon).

Why this exists:
  `moonc link-core` merges all imported `.core` files into a single OCaml heap
  before codegen, which OOMs on 8 GB RAM machines for 250+ MB `.core` projects.
  This script compiles each `chunk_NNN` independently to a standalone `.c` / `.o`
  via `moonc link-core -target native`, generates a zero-chunk-dependency
  `boot_split` package using `#owned(rt) extern "C"` declarations, and links
  all `.o` files together with `gcc`.

Single-binary Linux mode:
  Pass `--single-binary` (and/or `--embed-initrd`, `--embed-data`,
  `--embed-disk`, `--embed-data-img`) to embed binary payloads directly into
  the executable via `.incbin`, eliminating all external sidecar files at
  runtime. Pass `--static` on Linux to link a static executable.
"""

import argparse
import glob
import os
import re
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

MOON_HOME = os.environ.get("MOON_HOME", os.path.expanduser("~/.moon"))
MOONC = os.path.join(MOON_HOME, "bin", "moonc")
MOON_INCLUDE = os.path.join(MOON_HOME, "include")
MOON_LIB = os.path.join(MOON_HOME, "lib")
CC = os.environ.get("CC", "gcc")
OPT_LEVEL = os.environ.get("WASM2MOON_OPT", "-O1")
BUILTIN_CORE = os.path.join(
    MOON_LIB, "core", "_build", "native", "release", "bundle", "builtin", "builtin.core"
)
INT_CORE = os.path.join(
    MOON_LIB, "core", "_build", "native", "release", "bundle", "int", "int.core"
)
INT64_CORE = os.path.join(
    MOON_LIB, "core", "_build", "native", "release", "bundle", "int64", "int64.core"
)
UINT_CORE = os.path.join(
    MOON_LIB, "core", "_build", "native", "release", "bundle", "uint", "uint.core"
)
UINT64_CORE = os.path.join(
    MOON_LIB, "core", "_build", "native", "release", "bundle", "uint64", "uint64.core"
)
FLOAT_CORE = os.path.join(
    MOON_LIB, "core", "_build", "native", "release", "bundle", "float", "float.core"
)
DOUBLE_CORE = os.path.join(
    MOON_LIB, "core", "_build", "native", "release", "bundle", "double", "double.core"
)
REF_CORE = os.path.join(
    MOON_LIB, "core", "_build", "native", "release", "bundle", "ref", "ref.core"
)

# Mapping from logical blob key -> (getter C symbol, assembly label stem)
EMBED_SPECS = {
    "data": ("w2m_embed_data_ptr", "w2m_blob_data"),
    "initrd": ("w2m_embed_initrd_ptr", "w2m_blob_initrd"),
    "disk": ("w2m_embed_disk_ptr", "w2m_blob_disk"),
    "data_img": ("w2m_embed_data_img_ptr", "w2m_blob_data_img"),
}


def run(cmd, cwd=None):
    res = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(
            f"Command failed ({res.returncode}): {' '.join(cmd[:8])}...\n"
            f"STDOUT:\n{res.stdout[-1000:]}\nSTDERR:\n{res.stderr[-1500:]}"
        )
    return res


def escape_asm_string(path):
    return path.replace("\\", "\\\\").replace('"', '\\"')


def build_embedded_blobs(blobs, split_dir):
    """Compile requested binary payloads via `.incbin` + strong C getters.

    Returns a list of `.o` paths to pass to the final link step.
    """
    if not blobs:
        return []

    asm_lines = [
        "#ifdef __APPLE__",
        "#define SYM(name) _##name",
        ".section __DATA,__const",
        "#else",
        "#define SYM(name) name",
        ".section .rodata",
        "#endif",
        "",
    ]
    c_lines = [
        "#include <stddef.h>",
        "#include <stdint.h>",
        "",
    ]

    for key, raw_path in blobs.items():
        abs_path = os.path.abspath(raw_path)
        if not os.path.isfile(abs_path):
            raise FileNotFoundError(f"Embedded {key} file not found: {abs_path}")
        getter_sym, blob_sym = EMBED_SPECS[key]
        esc_path = escape_asm_string(abs_path)
        size = os.path.getsize(abs_path)
        print(f"[split-build] Embedding {key}: {abs_path} ({size:,} bytes)")

        asm_lines.extend([
            ".balign 8",
            f".globl SYM({blob_sym}_start)",
            f".globl SYM({blob_sym}_end)",
            f"SYM({blob_sym}_start):",
            f'    .incbin "{esc_path}"',
            f"SYM({blob_sym}_end):",
            "",
        ])
        c_lines.extend([
            f"extern const uint8_t {blob_sym}_start[];",
            f"extern const uint8_t {blob_sym}_end[];",
            f"const uint8_t *{getter_sym}(size_t *out_len) {{",
            f"  if (out_len) *out_len = (size_t)({blob_sym}_end - {blob_sym}_start);",
            f"  return {blob_sym}_start;",
            "}",
            "",
        ])

    asm_lines.extend([
        "#ifndef __APPLE__",
        '.section .note.GNU-stack,"",@progbits',
        "#endif",
        "",
    ])

    asm_path = os.path.join(split_dir, "embedded_blobs.S")
    asm_o = os.path.join(split_dir, "embedded_blobs_asm.o")
    c_path = os.path.join(split_dir, "embedded_blobs.c")
    c_o = os.path.join(split_dir, "embedded_blobs.o")

    with open(asm_path, "w", encoding="utf-8") as f:
        f.write("\n".join(asm_lines))
    with open(c_path, "w", encoding="utf-8") as f:
        f.write("\n".join(c_lines))

    run([CC, "-c", asm_path, "-o", asm_o])
    run([CC, "-c", "-O2", c_path, "-o", c_o])
    return [asm_o, c_o]


def parse_chunk_funcs(funcs_mbt_path):
    """Extract (func_name, params_str, ret_type) for every `pub fn f_NNN(...)`."""
    pat = re.compile(r"^pub fn (f_\d+)\(([^)]*)\) -> (\S+) \{", re.MULTILINE)
    text = open(funcs_mbt_path, "r", encoding="utf-8").read()
    return pat.findall(text)


def compile_chunk(proj_dir, mod_name, chunk_name, rt_core, split_dir, core_deps):
    funcs_path = os.path.join(proj_dir, chunk_name, "funcs.mbt")
    funcs = parse_chunk_funcs(funcs_path)
    if not funcs:
        return chunk_name, None, funcs

    chunk_core = os.path.join(
        proj_dir, "_build", "native", "debug", "build", chunk_name, f"{chunk_name}.core"
    )
    c_path = os.path.join(split_dir, f"{chunk_name}.c")
    o_path = os.path.join(split_dir, f"{chunk_name}.o")
    if os.path.exists(o_path) and os.path.exists(chunk_core):
        if os.path.getmtime(o_path) >= os.path.getmtime(chunk_core):
            return chunk_name, o_path, funcs

    export_arg = ",".join(f"{fn}:w2m_{fn}" for (fn, _, _) in funcs)
    cmd = [
        MOONC,
        "link-core",
        *core_deps,
        rt_core,
        chunk_core,
        "-main",
        f"{mod_name}/{chunk_name}",
        "-exported_functions",
        export_arg,
        "-target",
        "native",
        "-o",
        c_path,
    ]
    run(cmd)

    # Rename moonbit_init per chunk to avoid symbol collisions at link time
    run([
        CC,
        "-c",
        OPT_LEVEL,
        f"-I{MOON_INCLUDE}",
        f"-Dmoonbit_init=moonbit_init_{chunk_name}",
        "-Wno-everything",
        c_path,
        "-o",
        o_path,
    ])
    # Remove intermediate .c to save disk space
    os.remove(c_path)
    return chunk_name, o_path, funcs


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description="Split-object native builder for wasm2moon-generated MoonBit projects."
    )
    parser.add_argument(
        "project_dir",
        help="Path to the wasm2moon-generated MoonBit project directory",
    )
    parser.add_argument(
        "output_exe",
        nargs="?",
        default=None,
        help="Output native executable path (default: <project_dir>/_split/moon-linux)",
    )
    parser.add_argument(
        "-o",
        "--output",
        dest="output_opt",
        default=None,
        help="Output native executable path (overrides positional output_exe)",
    )
    parser.add_argument(
        "--single-binary",
        action="store_true",
        help=(
            "Auto-embed data.bin (if present in project_dir) and initrd.bin "
            "(from --embed-initrd, <project_dir>/initrd.bin, or ./initrd.bin) "
            "into a self-contained single executable."
        ),
    )
    parser.add_argument(
        "--embed-data",
        default=None,
        metavar="PATH",
        help="Embed Wasm data.bin payload into the executable",
    )
    parser.add_argument(
        "--embed-initrd",
        default=None,
        metavar="PATH",
        help="Embed Linux initrd.bin payload into the executable",
    )
    parser.add_argument(
        "--embed-disk",
        default=None,
        metavar="PATH",
        help="Embed optional kwblk disk.img (/dev/wda) payload into the executable",
    )
    parser.add_argument(
        "--embed-data-img",
        default=None,
        metavar="PATH",
        help="Embed optional kwblk data.img (/dev/wdb) payload into the executable",
    )
    parser.add_argument(
        "--static",
        action="store_true",
        help="Pass -static to the linker (Linux fully static executable)",
    )
    return parser.parse_args(argv)


def resolve_embedded_blobs(args, proj_dir):
    blobs = {}
    data_path = args.embed_data
    initrd_path = args.embed_initrd

    if args.single_binary:
        if not data_path:
            candidate = os.path.join(proj_dir, "data.bin")
            if os.path.isfile(candidate):
                data_path = candidate
        if not initrd_path:
            for candidate in (
                os.path.join(proj_dir, "initrd.bin"),
                os.path.abspath("initrd.bin"),
            ):
                if os.path.isfile(candidate):
                    initrd_path = candidate
                    break
        if not initrd_path:
            raise FileNotFoundError(
                "--single-binary requires initrd.bin: pass --embed-initrd <path> "
                f"or place initrd.bin in {proj_dir} or the current directory."
            )

    if data_path:
        blobs["data"] = data_path
    if initrd_path:
        blobs["initrd"] = initrd_path
    if args.embed_disk:
        blobs["disk"] = args.embed_disk
    if args.embed_data_img:
        blobs["data_img"] = args.embed_data_img
    return blobs


def main(argv=None):
    args = parse_args(sys.argv[1:] if argv is None else argv)

    proj_dir = os.path.abspath(args.project_dir)
    split_dir = os.path.join(proj_dir, "_split")
    os.makedirs(split_dir, exist_ok=True)
    out_raw = args.output_opt or args.output_exe
    out_exe = (
        os.path.abspath(out_raw)
        if out_raw
        else os.path.join(split_dir, "moon-linux")
    )

    blobs = resolve_embedded_blobs(args, proj_dir)

    moon_mod = open(os.path.join(proj_dir, "moon.mod")).read()
    m = re.search(r'name\s*=\s*"([^"]+)"', moon_mod)
    mod_name = m.group(1)

    chunks = sorted(
        os.path.basename(p)
        for p in glob.glob(os.path.join(proj_dir, "chunk_*"))
        if os.path.isdir(p)
    )
    print(f"[split-build] Project: {mod_name} ({len(chunks)} chunks)")

    # Step 1: Ensure rt.core and all chunk_NNN.core are built and up-to-date
    t0 = time.time()
    rt_core = os.path.join(proj_dir, "_build", "native", "debug", "build", "rt", "rt.core")
    stale_pkgs = []
    if not os.path.exists(rt_core):
        stale_pkgs.append("rt")
    for c in chunks:
        c_core = os.path.join(proj_dir, "_build", "native", "debug", "build", c, f"{c}.core")
        c_src = os.path.join(proj_dir, c, "funcs.mbt")
        if not os.path.exists(c_core) or os.path.getmtime(c_core) < os.path.getmtime(c_src):
            stale_pkgs.append(c)
    if stale_pkgs:
        print(f"[split-build] Building {len(stale_pkgs)} missing/stale .core files...")
        run(["moon", "build", "--target", "native", *stale_pkgs], cwd=proj_dir)

    core_deps = [
        p
        for p in [BUILTIN_CORE, INT_CORE, INT64_CORE, UINT_CORE, UINT64_CORE, FLOAT_CORE, DOUBLE_CORE, REF_CORE]
        if os.path.exists(p)
    ]

    # Step 2: Compile every chunk independently to .o in parallel
    print(f"[split-build] Compiling {len(chunks)} chunks independently to .o ...")
    chunk_objs = []
    all_funcs = {}  # fn_name -> (params_str, ret_type)
    workers = min(4, os.cpu_count() or 2)
    with ThreadPoolExecutor(max_workers=workers) as ex:
        futs = {
            ex.submit(compile_chunk, proj_dir, mod_name, c, rt_core, split_dir, core_deps): c
            for c in chunks
        }
        done = 0
        for fut in as_completed(futs):
            cname, o_path, funcs = fut.result()
            done += 1
            if o_path:
                chunk_objs.append(o_path)
            for fn, params_str, ret_ty in funcs:
                all_funcs[fn] = (params_str, ret_ty)
            if done % 16 == 0 or done == len(chunks):
                print(f"  compiled {done}/{len(chunks)} chunks ({time.time() - t0:.1f}s)")

    # Step 3: Create lightweight boot_split/ (imports ONLY rt/, calls chunks via extern "C")
    boot_split_dir = os.path.join(proj_dir, "boot_split")
    os.makedirs(boot_split_dir, exist_ok=True)
    with open(os.path.join(boot_split_dir, "moon.pkg"), "w") as f:
        f.write(f'import {{\n  "{mod_name}/rt" @rt,\n}}\n\nwarnings = "-1-2-10-14-15-37"\n')
    shutil.copy(
        os.path.join(proj_dir, "boot", "module.mbt"),
        os.path.join(boot_split_dir, "module.mbt"),
    )

    # Rewrite boot/register.mbt: replace @chunk_NNN.f_MMM with wrapper calling extern "C" w2m_f_MMM
    orig_reg = open(os.path.join(proj_dir, "boot", "register.mbt")).read()
    extern_lines = []
    for fn, (params_str, ret_ty) in sorted(all_funcs.items()):
        extern_lines.append(
            f'///|\n#owned(rt)\nextern "C" fn w2m_{fn}({params_str}) -> {ret_ty} = "w2m_{fn}"\n'
        )

    def repl_chunk_ref(match):
        fn = match.group(1)
        params_str, _ = all_funcs[fn]
        # Extract parameter names (rt, p_0, p_1, ...)
        pnames = [p.split(":")[0].strip() for p in params_str.split(",") if p.strip()]
        p_csv = ", ".join(pnames)
        return f"fn({p_csv}) {{ w2m_{fn}({p_csv}) }}"

    new_reg = re.sub(r"@chunk_\d+\.(f_\d+)", repl_chunk_ref, orig_reg)
    with open(os.path.join(boot_split_dir, "externs.mbt"), "w") as f:
        f.write("\n".join(extern_lines))
    with open(os.path.join(boot_split_dir, "register.mbt"), "w") as f:
        f.write(new_reg)

    # Point cmd/boot/moon.pkg to boot_split
    cmd_boot_pkg = os.path.join(proj_dir, "cmd", "boot", "moon.pkg")
    with open(cmd_boot_pkg, "w") as f:
        f.write(
            f'import {{\n  "{mod_name}/boot_split" @boot,\n  "{mod_name}/rt" @rt,\n}}\n\n'
            'pkgtype(kind: "executable")\nsupported_targets = "native"\n'
            'options(\n  "native-stub": ["ffi.c"],\n)\n'
        )

    # Step 4: Build cmd/boot + boot_split (.core -> C -> .o) — tiny, ZERO chunks!
    print("[split-build] Building boot_split + cmd/boot (zero chunk .core imports)...")
    run(["moon", "build", "--target", "native", "boot_split"], cwd=proj_dir)
    subprocess.run(["moon", "build", "--target", "native", "cmd/boot"], cwd=proj_dir, capture_output=True)

    boot_split_core = os.path.join(
        proj_dir, "_build", "native", "debug", "build", "boot_split", "boot_split.core"
    )
    cmd_boot_core = os.path.join(
        proj_dir, "_build", "native", "debug", "build", "cmd", "boot", "boot.core"
    )
    boot_main_c = os.path.join(split_dir, "boot_main.c")
    boot_main_o = os.path.join(split_dir, "boot_main.o")
    ffi_o = os.path.join(split_dir, "ffi.o")

    run([
        MOONC,
        "link-core",
        *core_deps,
        rt_core,
        boot_split_core,
        cmd_boot_core,
        "-main",
        f"{mod_name}/cmd/boot",
        "-target",
        "native",
        "-o",
        boot_main_c,
    ])

    run([
        CC,
        "-c",
        OPT_LEVEL,
        f"-I{MOON_INCLUDE}",
        "-Wno-everything",
        boot_main_c,
        "-o",
        boot_main_o,
    ])
    run([
        CC,
        "-c",
        OPT_LEVEL,
        f"-I{MOON_INCLUDE}",
        os.path.join(proj_dir, "cmd", "boot", "ffi.c"),
        "-o",
        ffi_o,
    ])

    # Step 4.5: Assemble and compile any embedded binary blobs (.incbin)
    embed_objs = build_embedded_blobs(blobs, split_dir)

    # Step 5: Link everything into the final native executable!
    print(f"[split-build] Linking {len(chunk_objs)} chunk objects into {out_exe} ...")
    runtime_objs = []
    for c_name in ["runtime.c", "env.c", "stdio.c", "utf.c"]:
        c_src = os.path.join(MOON_LIB, "runtime", c_name)
        if os.path.exists(c_src):
            obj = os.path.join(split_dir, c_name.replace(".c", ".o"))
            if not os.path.exists(obj):
                run([CC, "-c", "-O2", f"-I{MOON_INCLUDE}", c_src, "-o", obj])
            runtime_objs.append(obj)
    panic_c = os.path.join(split_dir, "panic_stub.c")
    panic_o = os.path.join(split_dir, "panic_stub.o")
    if not os.path.exists(panic_o):
        with open(panic_c, "w") as pf:
            pf.write(
                '#include <stdio.h>\n#include <stdlib.h>\n'
                'void moonbit_panic(void) {\n'
                '  fprintf(stderr, "\\n[moon-linux] moonbit_panic()\\n");\n'
                '  fflush(stderr);\n  abort();\n}\n'
            )
        run([CC, "-c", "-O2", panic_c, "-o", panic_o])
    runtime_objs.append(panic_o)
    for prebuilt in ["simdutf.o", "moonbit_simdutf.o"]:
        p_obj = os.path.join(MOON_LIB, prebuilt)
        if os.path.exists(p_obj):
            runtime_objs.append(p_obj)

    link_cmd = [
        CC,
        boot_main_o,
        ffi_o,
        *embed_objs,
        *sorted(chunk_objs),
        *runtime_objs,
        "-lpthread",
        "-lm",
        "-ldl",
        "-lstdc++",
        "-o",
        out_exe,
    ]
    if args.static:
        link_cmd.insert(1, "-static")
    run(link_cmd)
    print(f"[split-build] SUCCESS! Built {out_exe} in {time.time() - t0:.1f}s")


if __name__ == "__main__":
    main()
