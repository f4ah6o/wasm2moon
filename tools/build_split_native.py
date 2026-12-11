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
"""

import os
import re
import sys
import glob
import time
import shutil
import subprocess
from concurrent.futures import ThreadPoolExecutor, as_completed

MOON_HOME = os.environ.get("MOON_HOME", os.path.expanduser("~/.moon"))
MOONC = os.path.join(MOON_HOME, "bin", "moonc")
MOON_INCLUDE = os.path.join(MOON_HOME, "include")
MOON_LIB = os.path.join(MOON_HOME, "lib")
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


def run(cmd, cwd=None):
    res = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(
            f"Command failed ({res.returncode}): {' '.join(cmd[:8])}...\n"
            f"STDOUT:\n{res.stdout[-1000:]}\nSTDERR:\n{res.stderr[-1500:]}"
        )
    return res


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
        "gcc",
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


def main():
    if len(sys.argv) < 2:
        print("Usage: build_split_native.py <generated_project_dir> [output_exe]")
        sys.exit(1)

    proj_dir = os.path.abspath(sys.argv[1])
    split_dir = os.path.join(proj_dir, "_split")
    os.makedirs(split_dir, exist_ok=True)
    out_exe = (
        os.path.abspath(sys.argv[2])
        if len(sys.argv) >= 3
        else os.path.join(split_dir, "moon-linux")
    )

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
        "gcc",
        "-c",
        OPT_LEVEL,
        f"-I{MOON_INCLUDE}",
        "-Wno-everything",
        boot_main_c,
        "-o",
        boot_main_o,
    ])
    run([
        "gcc",
        "-c",
        OPT_LEVEL,
        f"-I{MOON_INCLUDE}",
        os.path.join(proj_dir, "cmd", "boot", "ffi.c"),
        "-o",
        ffi_o,
    ])

    # Step 5: Link everything into the final native executable!
    print(f"[split-build] Linking {len(chunk_objs)} chunk objects into {out_exe} ...")
    runtime_objs = []
    for c_name in ["runtime.c", "env.c", "stdio.c", "utf.c"]:
        c_src = os.path.join(MOON_LIB, "runtime", c_name)
        if os.path.exists(c_src):
            obj = os.path.join(split_dir, c_name.replace(".c", ".o"))
            if not os.path.exists(obj):
                run(["gcc", "-c", "-O2", f"-I{MOON_INCLUDE}", c_src, "-o", obj])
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
        run(["gcc", "-c", "-O2", panic_c, "-o", panic_o])
    runtime_objs.append(panic_o)
    for prebuilt in ["simdutf.o", "moonbit_simdutf.o"]:
        p_obj = os.path.join(MOON_LIB, prebuilt)
        if os.path.exists(p_obj):
            runtime_objs.append(p_obj)

    run([
        "gcc",
        boot_main_o,
        ffi_o,
        *sorted(chunk_objs),
        *runtime_objs,
        "-lpthread",
        "-lm",
        "-ldl",
        "-lstdc++",
        "-o",
        out_exe,
    ])
    print(f"[split-build] SUCCESS! Built {out_exe} in {time.time() - t0:.1f}s")


if __name__ == "__main__":
    main()
