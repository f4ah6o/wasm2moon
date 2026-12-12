#!/usr/bin/env python3
"""
WebAssembly Core Spec Test Runner for wasm2moon.

Converts official WebAssembly/spec `test/core/*.wast` files via `wasm-tools json-from-wast`,
transpiles each module with `wasm2moon`, generates MoonBit test harnesses for
`assert_return`, `assert_trap`, `action`, and checks `assert_malformed` / `assert_invalid`.
"""

import argparse
import concurrent.futures
import glob
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from collections import Counter, defaultdict


MOONBIT_KEYWORDS = {
    "_", "fn", "let", "mut", "if", "else", "while", "for", "loop", "match",
    "return", "break", "continue", "type", "struct", "enum", "trait",
    "impl", "pub", "priv", "in", "as", "is", "try", "catch", "raise",
    "test", "init", "main", "and", "or", "not", "const", "extern",
    "import", "export", "guard", "derive", "suberror", "noraise", "async",
    "with", "where", "using", "readonly", "local", "ref", "self", "super",
    "true", "false", "module", "package", "interface", "open", "defer",
}


def sanitize_ident(s: str) -> str:
    """Exact mirror of wasm2moon's emitter_rt.mbt sanitize_ident."""
    out = []
    for ch in s:
        if ("a" <= ch <= "z") or ("A" <= ch <= "Z") or ("0" <= ch <= "9") or ch == "_":
            out.append(ch)
        else:
            out.append("_")
    res = "".join(out)
    if not res:
        return "item"
    first = res[0]
    if ("0" <= first <= "9") or ("A" <= first <= "Z"):
        return "w_" + res
    if res in MOONBIT_KEYWORDS:
        return "w_" + res
    return res


def read_uleb128(data: bytes, pos: int):
    result = 0
    shift = 0
    while pos < len(data):
        b = data[pos]
        pos += 1
        result |= (b & 0x7F) << shift
        if (b & 0x80) == 0:
            return result, pos
        shift += 7
    raise ValueError("EOF in uleb128")


def parse_wasm_metadata(wasm_path: str):
    """Parse export names/kinds and import modules from a .wasm binary."""
    data = open(wasm_path, "rb").read()
    if len(data) < 8 or data[:4] != b"\x00asm":
        return {"exports": [], "imports": [], "has_state": False}
    pos = 8
    exports = []
    imports = []
    has_state = False
    while pos < len(data):
        sec_id = data[pos]
        pos += 1
        sec_len, pos = read_uleb128(data, pos)
        sec_end = pos + sec_len
        if sec_id == 2:  # Import
            cnt, p = read_uleb128(data, pos)
            for _ in range(cnt):
                mlen, p = read_uleb128(data, p)
                mod = data[p : p + mlen].decode("utf-8", errors="replace")
                p += mlen
                nlen, p = read_uleb128(data, p)
                name = data[p : p + nlen].decode("utf-8", errors="replace")
                p += nlen
                kind = data[p]
                p += 1
                imports.append((mod, name, kind))
                if kind == 0:
                    _, p = read_uleb128(data, p)
                elif kind == 1:  # table
                    p += 1
                    flags = data[p]; p += 1
                    _, p = read_uleb128(data, p)
                    if flags & 1:
                        _, p = read_uleb128(data, p)
                elif kind == 2:  # mem
                    flags = data[p]; p += 1
                    _, p = read_uleb128(data, p)
                    if flags & 1:
                        _, p = read_uleb128(data, p)
                elif kind == 3:  # global
                    p += 2
                else:
                    break
        elif sec_id in (4, 5, 6):  # table, memory, global
            has_state = True
        elif sec_id == 7:  # Export
            cnt, p = read_uleb128(data, pos)
            for _ in range(cnt):
                nlen, p = read_uleb128(data, p)
                name = data[p : p + nlen].decode("utf-8", errors="replace")
                p += nlen
                kind = data[p]
                p += 1
                idx, p = read_uleb128(data, p)
                exports.append((name, kind, idx))
        pos = sec_end
    return {"exports": exports, "imports": imports, "has_state": has_state}


def build_export_map(exports):
    """Map raw Wasm export name -> (mbt_method_name, kind)."""
    used = {"new": 1, "snapshot": 1, "restore": 1}
    mapping = {}
    for name, kind, _ in exports:
        base = sanitize_ident(name)
        if base not in used:
            used[base] = 1
            mname = base
        else:
            c = used[base]
            used[base] = c + 1
            mname = f"{base}_{c}"
        mapping[name] = (mname, kind)
    return mapping


def to_i32_signed(val_str: str) -> int:
    v = int(val_str) & 0xFFFFFFFF
    if v >= 0x80000000:
        v -= 0x100000000
    return v


def to_i64_signed(val_str: str) -> int:
    v = int(val_str) & 0xFFFFFFFFFFFFFFFF
    if v >= 0x8000000000000000:
        v -= 0x10000000000000000
    return v


def fmt_arg(arg: dict) -> str | None:
    t = arg.get("type")
    v = arg.get("value")
    if t == "i32":
        return f"({to_i32_signed(v)})"
    if t == "i64":
        return f"({to_i64_signed(v)}L)"
    if t == "f32":
        return f"Float::reinterpret_from_int({to_i32_signed(v)})"
    if t == "f64":
        return f"({to_i64_signed(v)}L).reinterpret_as_double()"
    if t in ("funcref", "externref"):
        if v == "null" or v is None:
            return "(-1)"
        return f"({to_i32_signed(v)})"
    return None


def fmt_check(var: str, exp: dict) -> str | None:
    t = exp.get("type")
    v = exp.get("value")
    if t == "i32":
        return f"({var} == {to_i32_signed(v)})"
    if t == "i64":
        return f"({var} == {to_i64_signed(v)}L)"
    if t == "f32":
        if v == "nan:canonical":
            return f"(({var}.reinterpret_as_int() & 0x7FFFFFFF) == 0x7FC00000)"
        if v == "nan:arithmetic":
            return f"(({var}.reinterpret_as_int() & 0x7FC00000) == 0x7FC00000)"
        return f"({var}.reinterpret_as_int() == {to_i32_signed(v)})"
    if t == "f64":
        if v == "nan:canonical":
            return f"(({var}.reinterpret_as_int64() & 0x7FFFFFFFFFFFFFFFL) == 0x7FF8000000000000L)"
        if v == "nan:arithmetic":
            return f"(({var}.reinterpret_as_int64() & 0x7FF8000000000000L) == 0x7FF8000000000000L)"
        return f"({var}.reinterpret_as_int64() == {to_i64_signed(v)}L)"
    if t in ("funcref", "externref"):
        if v == "null":
            return f"({var} == -1)"
        if v is None:
            return f"({var} >= 0)"
        return f"({var} == {to_i32_signed(v)})"
    return None


def run_wasm2moon(exe: str, wasm_path: str, out_dir: str, mod_name: str):
    r = subprocess.run(
        [exe, wasm_path, out_dir, mod_name, "250", "--inline-data"],
        capture_output=True, text=True, timeout=30
    )
    out = (r.stdout + "\n" + r.stderr).strip()
    if r.returncode != 0 or "error:" in out or not os.path.exists(os.path.join(out_dir, "moon.mod")):
        err_line = ""
        for line in out.splitlines():
            if "error:" in line.lower() or "abort" in line.lower() or "panic" in line.lower():
                err_line = line.strip()
                break
        if not err_line and out:
            err_line = out.splitlines()[-1].strip()
        return False, err_line or "transpile failed"
    return True, out


def classify_compile_error(stderr: str) -> str:
    if "Parse error, unexpected token" in stderr:
        m = re.search(r"unexpected token `([^`]+)`", stderr)
        return f"keyword/parse error (`{m.group(1)}`)" if m else "parse error"
    if "Expr Type Mismatch" in stderr or "type mismatch" in stderr.lower():
        return "type mismatch"
    if "is unbound" in stderr or "not found" in stderr:
        return "unbound identifier"
    if "Duplicate" in stderr or "already defined" in stderr:
        return "duplicate symbol"
    for line in stderr.splitlines():
        if "Error:" in line or "error:" in line:
            return line.strip()[:80]
    return "compile error"


def run_module_block(
    wast_name: str,
    mod_idx: int,
    wasm_path: str,
    commands: list,
    exe: str,
    target: str,
    work_root: str,
):
    res = {
        "wast": wast_name,
        "mod_idx": mod_idx,
        "transpile_ok": False,
        "compile_ok": False,
        "skipped_reason": None,
        "error": None,
        "assert_return_total": 0,
        "assert_return_pass": 0,
        "assert_return_fail": 0,
        "assert_return_skip": 0,
        "assert_trap_total": 0,
        "assert_trap_pass": 0,
        "assert_trap_fail": 0,
        "assert_trap_skip": 0,
        "fail_samples": [],
    }

    meta = parse_wasm_metadata(wasm_path)
    # Check if module has non-empty imports that require linking
    non_func_imports = [imp for imp in meta["imports"] if imp[2] != 0]
    non_spectest_imports = [imp for imp in meta["imports"] if imp[0] != "spectest"]
    if non_spectest_imports or non_func_imports:
        res["skipped_reason"] = "imports/linking"
        for c in commands:
            if c["type"] == "assert_return":
                res["assert_return_total"] += 1
                res["assert_return_skip"] += 1
            elif c["type"] == "assert_trap":
                res["assert_trap_total"] += 1
                res["assert_trap_skip"] += 1
        return res

    out_dir = os.path.join(work_root, f"{wast_name}_m{mod_idx}")
    os.makedirs(out_dir, exist_ok=True)
    ok, msg = run_wasm2moon(exe, wasm_path, out_dir, f"spec/{wast_name}_m{mod_idx}")
    if not ok:
        res["error"] = msg
        for c in commands:
            if c["type"] == "assert_return":
                res["assert_return_total"] += 1
                res["assert_return_fail"] += 1
            elif c["type"] == "assert_trap":
                res["assert_trap_total"] += 1
                res["assert_trap_fail"] += 1
        return res
    res["transpile_ok"] = True

    export_map = build_export_map(meta["exports"])

    # Build MoonBit test file inside boot/
    # For assert_return & action: one sequential runner test that checks each assertion
    # and reports exact pass/fail counts via a fail message or individual tests.
    # Better: generate a `test "spec_returns"` that records failed lines in an Array[String]
    # and asserts it's empty with a machine-readable failure summary!
    # And for each assert_trap, generate `test "panic trap_<idx>_L<line>"`.
    lines = []
    lines.append("///|")
    lines.append('test "spec_returns" {')
    lines.append("  let m = Module::new()")
    lines.append("  ignore(m)")
    lines.append("  let fails : Array[String] = []")

    prior_calls = []
    trap_tests = []
    ret_idx = 0
    trap_idx = 0

    for c in commands:
        ctype = c["type"]
        line_no = c.get("line", 0)
        act = c.get("action")
        if not act:
            continue
        if act.get("module") is not None:
            # Named cross-module call
            if ctype == "assert_return":
                res["assert_return_total"] += 1
                res["assert_return_skip"] += 1
            elif ctype == "assert_trap":
                res["assert_trap_total"] += 1
                res["assert_trap_skip"] += 1
            continue

        field = act.get("field", "")
        if field not in export_map:
            if ctype == "assert_return":
                res["assert_return_total"] += 1
                res["assert_return_skip"] += 1
            elif ctype == "assert_trap":
                res["assert_trap_total"] += 1
                res["assert_trap_skip"] += 1
            continue

        mname, kind = export_map[field]
        atype = act.get("type")
        if atype == "invoke":
            raw_args = act.get("args", [])
            fmt_args = [fmt_arg(a) for a in raw_args]
            if any(x is None for x in fmt_args):
                if ctype == "assert_return":
                    res["assert_return_total"] += 1
                    res["assert_return_skip"] += 1
                elif ctype == "assert_trap":
                    res["assert_trap_total"] += 1
                    res["assert_trap_skip"] += 1
                continue
            call_expr = f"m.{mname}({', '.join(fmt_args)})"
        elif atype == "get":
            call_expr = f"m.{mname}()"
        else:
            continue

        if ctype == "action":
            lines.append(f"  ignore({call_expr})")
            if meta["has_state"]:
                prior_calls.append(f"  ignore({call_expr})")
        elif ctype == "assert_return":
            res["assert_return_total"] += 1
            expected = c.get("expected", [])
            if len(expected) == 0:
                lines.append(f"  {call_expr}")
                if meta["has_state"]:
                    prior_calls.append(f"  {call_expr}")
            elif len(expected) == 1:
                vname = f"_r{ret_idx}"
                chk = fmt_check(vname, expected[0])
                if chk is None:
                    res["assert_return_skip"] += 1
                    res["assert_return_total"] -= 1
                    continue
                lines.append(f"  let {vname} = {call_expr}")
                lines.append(f'  if !{chk} {{ fails.push("L{line_no}:{mname}") }}')
                if meta["has_state"]:
                    prior_calls.append(f"  ignore({call_expr})")
            else:
                vnames = [f"_r{ret_idx}_{k}" for k in range(len(expected))]
                chks = [fmt_check(vnames[k], expected[k]) for k in range(len(expected))]
                if any(x is None for x in chks):
                    res["assert_return_skip"] += 1
                    res["assert_return_total"] -= 1
                    continue
                lines.append(f"  let ({', '.join(vnames)}) = {call_expr}")
                cond = " && ".join(chks)
                lines.append(f'  if !({cond}) {{ fails.push("L{line_no}:{mname}") }}')
                if meta["has_state"]:
                    prior_calls.append(f"  ignore({call_expr})")
            ret_idx += 1
        elif ctype == "assert_trap":
            res["assert_trap_total"] += 1
            tlines = [
                "///|",
                f'test "panic trap_{trap_idx}_L{line_no}" {{',
                "  let m = Module::new()",
            ]
            if meta["has_state"] and len(prior_calls) <= 100:
                tlines.extend(prior_calls)
            tlines.append(f"  ignore({call_expr})")
            tlines.append("}")
            trap_tests.append("\n".join(tlines))
            trap_idx += 1

    lines.append("  if fails.length() > 0 {")
    lines.append('    let sb = StringBuilder()')
    lines.append('    sb.write_string("SPEC_FAILS=" + fails.length().to_string() + ":")')
    lines.append("    for i = 0; i < fails.length() && i < 8; i = i + 1 {")
    lines.append('      if i > 0 { sb.write_string(",") }')
    lines.append("      sb.write_string(fails[i])")
    lines.append("    }")
    lines.append("    fail(sb.to_string())")
    lines.append("  }")
    lines.append("}")

    test_code = "\n".join(lines) + "\n\n" + "\n\n".join(trap_tests) + "\n"
    with open(os.path.join(out_dir, "boot", "spec_test.mbt"), "w") as f:
        f.write(test_code)

    r = subprocess.run(
        ["moon", "test", "--target", target],
        cwd=out_dir,
        capture_output=True,
        text=True,
        timeout=60,
    )
    combined = r.stdout + "\n" + r.stderr
    # Check if compilation failed
    if "Total tests:" not in combined:
        res["compile_ok"] = False
        res["error"] = classify_compile_error(combined)
        res["assert_return_fail"] = res["assert_return_total"] - res["assert_return_skip"]
        res["assert_trap_fail"] = res["assert_trap_total"] - res["assert_trap_skip"]
        return res

    res["compile_ok"] = True
    # Parse spec_returns outcome
    active_returns = res["assert_return_total"] - res["assert_return_skip"]
    active_traps = res["assert_trap_total"] - res["assert_trap_skip"]

    m_fails = re.search(r"SPEC_FAILS=(\d+):([^\n\r\"]*)", combined)
    if m_fails:
        nf = int(m_fails.group(1))
        res["assert_return_fail"] = nf
        res["assert_return_pass"] = max(0, active_returns - nf)
        res["fail_samples"] = [x for x in m_fails.group(2).split(",") if x][:5]
    elif 'test spec_returns failed' in combined or 'spec_returns failed' in combined:
        # Crashed / trapped unexpectedly during spec_returns!
        res["assert_return_fail"] = active_returns
        res["assert_return_pass"] = 0
        res["fail_samples"] = ["runtime trap/crash in spec_returns"]
    else:
        res["assert_return_pass"] = active_returns
        res["assert_return_fail"] = 0

    # Parse trap test failures
    failed_traps = re.findall(r"test panic trap_\d+_L\d+ failed", combined)
    # Also check moon test failure format: `test ... failed:` or `FAILED`
    m_tot = re.search(r"Total tests: (\d+), passed: (\d+), failed: (\d+)", combined)
    if m_tot:
        total_t = int(m_tot.group(1))
        failed_t = int(m_tot.group(3))
        ret_test_failed = 1 if (res["assert_return_fail"] > 0) else 0
        trap_failed = max(0, failed_t - ret_test_failed)
        trap_failed = min(trap_failed, active_traps)
        res["assert_trap_fail"] = trap_failed
        res["assert_trap_pass"] = active_traps - trap_failed
    else:
        res["assert_trap_fail"] = len(failed_traps)
        res["assert_trap_pass"] = max(0, active_traps - len(failed_traps))

    return res


def check_negative_modules(exe: str, items: list, work_root: str):
    """Check assert_malformed (binary) and assert_invalid: pass if wasm2moon rejects them."""
    passed = 0
    failed = 0
    for idx, (wast_name, wasm_path, kind) in enumerate(items):
        out_dir = os.path.join(work_root, f"neg_{idx}")
        os.makedirs(out_dir, exist_ok=True)
        ok, _ = run_wasm2moon(exe, wasm_path, out_dir, f"spec/neg_{idx}")
        if not ok:
            passed += 1  # properly rejected
        else:
            failed += 1  # silently accepted
        shutil.rmtree(out_dir, ignore_errors=True)
    return passed, failed


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--spec-json-dir", default="/tmp/spec_json")
    ap.add_argument("--wasm2moon-exe", required=True)
    ap.add_argument("--target", default="js", choices=["js", "native"])
    ap.add_argument("--filter", default="", help="Comma-separated wast basenames to run")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--check-negative", action="store_true")
    ap.add_argument("--out-json", default="")
    args = ap.parse_args()

    t0 = time.time()
    json_files = sorted(glob.glob(os.path.join(args.spec_json_dir, "*", "*.json")))
    if args.filter:
        wanted = set(args.filter.split(","))
        json_files = [
            jf for jf in json_files
            if os.path.splitext(os.path.basename(jf))[0] in wanted
        ]

    work_root = tempfile.mkdtemp(prefix="w2m_spec_")
    tasks = []
    neg_malformed = []
    neg_invalid = []

    for jf in json_files:
        wast_name = os.path.splitext(os.path.basename(jf))[0]
        jdir = os.path.dirname(jf)
        data = json.load(open(jf))
        cmds = data["commands"]

        cur_mod = None
        cur_cmds = []
        mod_idx = 0

        for c in cmds:
            ct = c["type"]
            if ct == "module":
                if cur_mod is not None and cur_cmds:
                    tasks.append((wast_name, mod_idx, cur_mod, cur_cmds))
                    mod_idx += 1
                if c.get("module_type", "binary") == "binary" and "filename" in c:
                    cur_mod = os.path.join(jdir, c["filename"])
                    cur_cmds = []
                else:
                    cur_mod = None
                    cur_cmds = []
            elif ct in ("assert_return", "assert_trap", "action"):
                if cur_mod is not None:
                    cur_cmds.append(c)
            elif ct == "assert_malformed" and c.get("module_type") == "binary" and "filename" in c:
                neg_malformed.append((wast_name, os.path.join(jdir, c["filename"]), "malformed"))
            elif ct == "assert_invalid" and c.get("module_type", "binary") == "binary" and "filename" in c:
                neg_invalid.append((wast_name, os.path.join(jdir, c["filename"]), "invalid"))

        if cur_mod is not None and cur_cmds:
            tasks.append((wast_name, mod_idx, cur_mod, cur_cmds))

    print(f"Running {len(tasks)} module blocks across {len(json_files)} .wast files (target={args.target}, jobs={args.jobs})...")

    results = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        futs = [
            pool.submit(run_module_block, wn, mi, wp, cs, args.wasm2moon_exe, args.target, work_root)
            for (wn, mi, wp, cs) in tasks
        ]
        for f in concurrent.futures.as_completed(futs):
            results.append(f.result())

    # Aggregate
    by_wast = defaultdict(lambda: {
        "mods": 0, "transpile_ok": 0, "compile_ok": 0, "skipped_mods": 0,
        "ret_total": 0, "ret_pass": 0, "ret_fail": 0, "ret_skip": 0,
        "trap_total": 0, "trap_pass": 0, "trap_fail": 0, "trap_skip": 0,
        "errors": Counter(), "fail_samples": [],
    })
    totals = Counter()
    error_reasons = Counter()

    for r in results:
        w = by_wast[r["wast"]]
        w["mods"] += 1
        totals["mods"] += 1
        if r["skipped_reason"]:
            w["skipped_mods"] += 1
            totals["skipped_mods"] += 1
        if r["transpile_ok"]:
            w["transpile_ok"] += 1
            totals["transpile_ok"] += 1
        if r["compile_ok"]:
            w["compile_ok"] += 1
            totals["compile_ok"] += 1
        if r["error"]:
            w["errors"][r["error"]] += 1
            error_reasons[r["error"]] += 1
        for k in ("assert_return_total", "assert_return_pass", "assert_return_fail", "assert_return_skip",
                  "assert_trap_total", "assert_trap_pass", "assert_trap_fail", "assert_trap_skip"):
            short = k.replace("assert_return_", "ret_").replace("assert_trap_", "trap_")
            w[short] += r[k]
            totals[short] += r[k]
        if r["fail_samples"] and len(w["fail_samples"]) < 5:
            w["fail_samples"].extend(r["fail_samples"][: 5 - len(w["fail_samples"])])

    neg_stats = {}
    if args.check_negative:
        mp, mf = check_negative_modules(args.wasm2moon_exe, neg_malformed, work_root)
        ip, inf = check_negative_modules(args.wasm2moon_exe, neg_invalid, work_root)
        neg_stats = {
            "malformed_pass": mp, "malformed_fail": mf,
            "invalid_pass": ip, "invalid_fail": inf,
        }

    elapsed = time.time() - t0
    shutil.rmtree(work_root, ignore_errors=True)

    runnable_mods = totals["mods"] - totals["skipped_mods"]
    active_ret = totals["ret_total"] - totals["ret_skip"]
    active_trap = totals["trap_total"] - totals["trap_skip"]
    active_all = active_ret + active_trap
    pass_all = totals["ret_pass"] + totals["trap_pass"]

    print("\n=== SUMMARY ===")
    print(f"Elapsed: {elapsed:.1f}s")
    print(f"Modules: {totals['mods']} total, {totals['skipped_mods']} skipped (linking/imports), {runnable_mods} runnable")
    if runnable_mods:
        print(f"  Transpile OK: {totals['transpile_ok']}/{runnable_mods} ({100*totals['transpile_ok']/runnable_mods:.1f}%)")
        print(f"  Compile OK:   {totals['compile_ok']}/{runnable_mods} ({100*totals['compile_ok']/runnable_mods:.1f}%)")
    if active_ret:
        print(f"assert_return: {totals['ret_pass']}/{active_ret} ({100*totals['ret_pass']/active_ret:.1f}%) [skipped: {totals['ret_skip']}]")
    if active_trap:
        print(f"assert_trap:   {totals['trap_pass']}/{active_trap} ({100*totals['trap_pass']/active_trap:.1f}%) [skipped: {totals['trap_skip']}]")
    if active_all:
        print(f"OVERALL EXEC:  {pass_all}/{active_all} ({100*pass_all/active_all:.1f}%)")
    if neg_stats:
        mt = neg_stats["malformed_pass"] + neg_stats["malformed_fail"]
        it = neg_stats["invalid_pass"] + neg_stats["invalid_fail"]
        if mt:
            print(f"assert_malformed (bin): {neg_stats['malformed_pass']}/{mt} ({100*neg_stats['malformed_pass']/mt:.1f}%)")
        if it:
            print(f"assert_invalid:         {neg_stats['invalid_pass']}/{it} ({100*neg_stats['invalid_pass']/it:.1f}%)")

    print("\nTop module errors:")
    for err, cnt in error_reasons.most_common(15):
        print(f"  {cnt:4d}x  {err}")

    if args.out_json:
        out_obj = {
            "elapsed_sec": round(elapsed, 2),
            "totals": dict(totals),
            "error_reasons": dict(error_reasons.most_common(30)),
            "neg_stats": neg_stats,
            "by_wast": {k: {**v, "errors": dict(v["errors"])} for k, v in sorted(by_wast.items())},
        }
        with open(args.out_json, "w") as f:
            json.dump(out_obj, f, indent=2)


if __name__ == "__main__":
    main()
