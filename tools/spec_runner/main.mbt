///|
struct RunnerArgs {
  spec_json_dir : String
  target : String
  filter : Array[String]
  jobs : Int32
  check_negative : Bool
  out_json : String
  show_help : Bool
}

///|
fn print_usage() -> Unit {
  println(
    "Usage: moon run tools/spec_runner -- [--spec-json-dir DIR] [--target js|native] [--filter a,b] [--jobs N] [--check-negative] [--out-json FILE]",
  )
}

///|
fn split_csv(s : String) -> Array[String] {
  let out : Array[String] = []
  let sb = StringBuilder()
  for ch in s {
    if ch == ',' {
      let item = @common.trim_ascii(sb.to_string())
      if item.length() > 0 {
        out.push(item)
      }
      sb.reset()
    } else {
      sb.write_char(ch)
    }
  }
  let last = @common.trim_ascii(sb.to_string())
  if last.length() > 0 {
    out.push(last)
  }
  out
}

///|
fn parse_args(args : Array[String]) -> Result[RunnerArgs, String] {
  let mut spec_json_dir = "/tmp/spec_json"
  let mut target = "js"
  let mut filter : Array[String] = []
  let mut jobs = @sys.cpu_count()
  if jobs < 1 {
    jobs = 1
  }
  let mut check_negative = false
  let mut out_json = ""
  let mut show_help = false

  let mut i = 0
  while i < args.length() {
    let a = args[i]
    if a == "-h" || a == "--help" {
      show_help = true
    } else if a == "--spec-json-dir" {
      if i + 1 >= args.length() {
        return Err("error: --spec-json-dir requires a value")
      }
      i += 1
      spec_json_dir = args[i]
    } else if a == "--target" {
      if i + 1 >= args.length() {
        return Err("error: --target requires a value")
      }
      i += 1
      target = args[i]
      if target != "js" && target != "native" {
        return Err("error: --target must be 'js' or 'native'")
      }
    } else if a == "--filter" {
      if i + 1 >= args.length() {
        return Err("error: --filter requires a value")
      }
      i += 1
      filter = split_csv(args[i])
    } else if a == "--jobs" {
      if i + 1 >= args.length() {
        return Err("error: --jobs requires a value")
      }
      i += 1
      jobs = @common.parse_int_or(args[i], 4)
      if jobs < 1 {
        jobs = 1
      }
    } else if a == "--check-negative" {
      check_negative = true
    } else if a == "--out-json" {
      if i + 1 >= args.length() {
        return Err("error: --out-json requires a value")
      }
      i += 1
      out_json = args[i]
    } else {
      return Err("error: unknown argument \{a}")
    }
    i += 1
  }

  Ok({
    spec_json_dir,
    target,
    filter,
    jobs,
    check_negative,
    out_json,
    show_help,
  })
}

///|
fn sanitize_ident(s : String) -> String {
  let sb = StringBuilder(capacity=s.length() + 4)
  for ch in s {
    if (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '_' {
      sb.write_char(ch)
    } else {
      sb.write_char('_')
    }
  }
  let res = sb.to_string()
  if res.length() == 0 {
    return "item"
  }
  let first = res[0]
  if (first >= '0' && first <= '9') || (first >= 'A' && first <= 'Z') {
    "w_" + res
  } else if res == "_" ||
    res == "fn" ||
    res == "let" ||
    res == "mut" ||
    res == "if" ||
    res == "else" ||
    res == "while" ||
    res == "for" ||
    res == "loop" ||
    res == "match" ||
    res == "return" ||
    res == "break" ||
    res == "continue" ||
    res == "type" ||
    res == "struct" ||
    res == "enum" ||
    res == "trait" ||
    res == "impl" ||
    res == "pub" ||
    res == "priv" ||
    res == "in" ||
    res == "as" ||
    res == "is" ||
    res == "try" ||
    res == "catch" ||
    res == "raise" ||
    res == "test" ||
    res == "init" ||
    res == "main" ||
    res == "and" ||
    res == "or" ||
    res == "not" ||
    res == "const" ||
    res == "extern" ||
    res == "import" ||
    res == "export" ||
    res == "guard" ||
    res == "derive" ||
    res == "suberror" ||
    res == "noraise" ||
    res == "async" ||
    res == "with" ||
    res == "where" ||
    res == "using" ||
    res == "readonly" ||
    res == "local" ||
    res == "ref" ||
    res == "self" ||
    res == "super" ||
    res == "true" ||
    res == "false" ||
    res == "module" ||
    res == "package" ||
    res == "interface" ||
    res == "open" ||
    res == "defer" {
    "w_" + res
  } else {
    res
  }
}

///|
fn build_export_map(exports : Array[@w2m.Export]) -> Map[String, String] {
  let used : Map[String, Int32] = Map([])
  used["new"] = 1
  used["snapshot"] = 1
  used["restore"] = 1
  let mapping : Map[String, String] = Map([])
  for exp in exports {
    let base = sanitize_ident(exp.name)
    let mname = match used.get(base) {
      None => {
        used[base] = 1
        base
      }
      Some(c) => {
        used[base] = c + 1
        "\{base}_\{c}"
      }
    }
    mapping[exp.name] = mname
  }
  mapping
}

///|
fn json_obj_get(obj : Map[String, Json], key : String) -> Json? {
  obj.get(key)
}

///|
fn json_get_string(obj : Map[String, Json], key : String) -> String? {
  match obj.get(key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

///|
fn json_get_int(obj : Map[String, Json], key : String) -> Int32 {
  match obj.get(key) {
    Some(Number(n, ..)) => n.to_int()
    _ => 0
  }
}

///|
fn json_get_array(obj : Map[String, Json], key : String) -> Array[Json] {
  match obj.get(key) {
    Some(Array(a)) => a
    _ => []
  }
}

///|
fn parse_u64_str(s : String) -> UInt64 {
  let mut neg = false
  let mut acc : UInt64 = 0UL
  let mut first = true
  for ch in s {
    if first && ch == '-' {
      neg = true
    } else if ch >= '0' && ch <= '9' {
      acc = acc * 10UL + (ch.to_int() - '0'.to_int()).to_uint64()
    }
    first = false
  }
  if neg {
    0UL - acc
  } else {
    acc
  }
}

///|
fn to_i32_signed(s : String) -> Int32 {
  parse_u64_str(s).to_uint().reinterpret_as_int()
}

///|
fn to_i64_signed(s : String) -> Int64 {
  parse_u64_str(s).reinterpret_as_int64()
}

///|
fn fmt_arg(arg : Json) -> String? {
  match arg {
    Object(obj) => {
      let t = match json_get_string(obj, "type") {
        Some(s) => s
        None => return None
      }
      let v = json_get_string(obj, "value")
      match t {
        "i32" =>
          match v {
            Some(s) => Some("(\{to_i32_signed(s)})")
            None => None
          }
        "i64" =>
          match v {
            Some(s) => Some("(\{to_i64_signed(s)}L)")
            None => None
          }
        "f32" =>
          match v {
            Some(s) => Some("Float::reinterpret_from_int(\{to_i32_signed(s)})")
            None => None
          }
        "f64" =>
          match v {
            Some(s) => Some("(\{to_i64_signed(s)}L).reinterpret_as_double()")
            None => None
          }
        "funcref" | "externref" =>
          match v {
            None | Some("null") => Some("(-1)")
            Some(s) => Some("(\{to_i32_signed(s)})")
          }
        _ => None
      }
    }
    _ => None
  }
}

///|
fn fmt_check(var_name : String, exp : Json) -> String? {
  match exp {
    Object(obj) => {
      let t = match json_get_string(obj, "type") {
        Some(s) => s
        None => return None
      }
      let v = json_get_string(obj, "value")
      match t {
        "i32" =>
          match v {
            Some(s) => Some("(\{var_name} == \{to_i32_signed(s)})")
            None => None
          }
        "i64" =>
          match v {
            Some(s) => Some("(\{var_name} == \{to_i64_signed(s)}L)")
            None => None
          }
        "f32" =>
          match v {
            Some("nan:canonical") =>
              Some(
                "((\{var_name}.reinterpret_as_int() & 0x7FFFFFFF) == 0x7FC00000)",
              )
            Some("nan:arithmetic") =>
              Some(
                "((\{var_name}.reinterpret_as_int() & 0x7FC00000) == 0x7FC00000)",
              )
            Some(s) =>
              Some("(\{var_name}.reinterpret_as_int() == \{to_i32_signed(s)})")
            None => None
          }
        "f64" =>
          match v {
            Some("nan:canonical") =>
              Some(
                "((\{var_name}.reinterpret_as_int64() & 0x7FFFFFFFFFFFFFFFL) == 0x7FF8000000000000L)",
              )
            Some("nan:arithmetic") =>
              Some(
                "((\{var_name}.reinterpret_as_int64() & 0x7FF8000000000000L) == 0x7FF8000000000000L)",
              )
            Some(s) =>
              Some(
                "(\{var_name}.reinterpret_as_int64() == \{to_i64_signed(s)}L)",
              )
            None => None
          }
        "funcref" | "externref" =>
          match v {
            Some("null") => Some("(\{var_name} == -1)")
            None => Some("(\{var_name} >= 0)")
            Some(s) => Some("(\{var_name} == \{to_i32_signed(s)})")
          }
        _ => None
      }
    }
    _ => None
  }
}

///|
struct ModuleTask {
  wast_name : String
  mod_idx : Int32
  wasm_path : String
  commands : Array[Map[String, Json]]
}

///|
struct ModuleResult {
  mut transpile_ok : Bool
  mut compile_ok : Bool
  mut skipped_reason : String?
  mut error : String?
  mut ret_total : Int32
  mut ret_pass : Int32
  mut ret_fail : Int32
  mut ret_skip : Int32
  mut trap_total : Int32
  mut trap_pass : Int32
  mut trap_skip : Int32
  fail_samples : Array[String]
}

///|
fn ModuleResult::new() -> ModuleResult {
  {
    transpile_ok: false,
    compile_ok: false,
    skipped_reason: None,
    error: None,
    ret_total: 0,
    ret_pass: 0,
    ret_fail: 0,
    ret_skip: 0,
    trap_total: 0,
    trap_pass: 0,
    trap_skip: 0,
    fail_samples: [],
  }
}

///|
struct PendingTestJob {
  res : ModuleResult
  out_dir : String
}

///|
struct RunningJob {
  job : PendingTestJob
  out_log : String
  err_log : String
}

///|
fn classify_compile_error(combined : String) -> String {
  for line in @common.split_lines(combined) {
    if line.contains("Parse error, unexpected token") {
      return "parse error: " + @common.trim_ascii(line)
    }
    if line.contains("Expr Type Mismatch") || line.contains("type mismatch") {
      return "type mismatch"
    }
    if line.contains("is unbound") || line.contains("not found") {
      return "unbound identifier"
    }
    if line.contains("Duplicate") || line.contains("already defined") {
      return "duplicate symbol"
    }
  }
  for line in @common.split_lines(combined) {
    if line.contains("Error:") || line.contains("error:") {
      return @common.tail_string(@common.trim_ascii(line), 80)
    }
  }
  "compile error"
}

///|
fn parse_int_from_chars(chars : Array[Char], start : Int32) -> (Int32, Int32) {
  let mut i = start
  let mut acc = 0
  let n = chars.length()
  while i < n && chars[i] >= '0' && chars[i] <= '9' {
    acc = acc * 10 + (chars[i].to_int() - '0'.to_int())
    i += 1
  }
  (acc, i)
}

///|
fn find_substr(haystack : String, needle : String) -> Int32 {
  match haystack.find(needle) {
    Some(idx) => idx
    None => -1
  }
}

///|
fn parse_total_tests(combined : String) -> (Int32, Int32, Int32)? {
  let marker = "Total tests: "
  let pos = find_substr(combined, marker)
  if pos < 0 {
    return None
  }
  let chars = combined.to_array()
  let (tot, p1) = parse_int_from_chars(chars, pos + marker.length())
  let tail1 = @common.slice_chars(chars, p1, chars.length())
  let p_marker = ", passed: "
  let p_pos = find_substr(tail1, p_marker)
  if p_pos < 0 {
    return None
  }
  let t1_chars = tail1.to_array()
  let (passed, p2) = parse_int_from_chars(t1_chars, p_pos + p_marker.length())
  let tail2 = @common.slice_chars(t1_chars, p2, t1_chars.length())
  let f_marker = ", failed: "
  let f_pos = find_substr(tail2, f_marker)
  if f_pos < 0 {
    return None
  }
  let t2_chars = tail2.to_array()
  let (failed, _) = parse_int_from_chars(t2_chars, f_pos + f_marker.length())
  Some((tot, passed, failed))
}

///|
fn parse_spec_fails(combined : String) -> (Int32, Array[String])? {
  let marker = "SPEC_FAILS="
  let pos = find_substr(combined, marker)
  if pos < 0 {
    return None
  }
  let chars = combined.to_array()
  let (nf, p1) = parse_int_from_chars(chars, pos + marker.length())
  let samples : Array[String] = []
  if p1 < chars.length() && chars[p1] == ':' {
    let mut i = p1 + 1
    let sb = StringBuilder()
    while i < chars.length() &&
          chars[i] != '\n' &&
          chars[i] != '\r' &&
          chars[i] != '"' {
      if chars[i] == ',' {
        let s = sb.to_string()
        if s.length() > 0 && samples.length() < 5 {
          samples.push(s)
        }
        sb.reset()
      } else {
        sb.write_char(chars[i])
      }
      i += 1
    }
    let last = sb.to_string()
    if last.length() > 0 && samples.length() < 5 {
      samples.push(last)
    }
  }
  Some((nf, samples))
}

///|
fn prepare_module_job(
  task : ModuleTask,
  work_root : String,
) -> (ModuleResult, PendingTestJob?) {
  let res = ModuleResult::new()
  let wasm_bytes = @sys.read_file(task.wasm_path)
  let m = @w2m.decode(wasm_bytes) catch {
    @w2m.DecodeError(msg) => {
      res.error = Some("DecodeError: " + msg)
      for c in task.commands {
        match json_get_string(c, "type") {
          Some("assert_return") => {
            res.ret_total += 1
            res.ret_fail += 1
          }
          Some("assert_trap") => res.trap_total += 1
          _ => ()
        }
      }
      return (res, None)
    }
  }

  // Skip modules requiring cross-module linking or non-func imports
  let mut needs_linking = false
  for imp in m.imports {
    if imp.module_name != "spectest" {
      needs_linking = true
      break
    }
    match imp.desc {
      Func(_) => ()
      _ => {
        needs_linking = true
        break
      }
    }
  }
  if needs_linking {
    res.skipped_reason = Some("imports/linking")
    for c in task.commands {
      match json_get_string(c, "type") {
        Some("assert_return") => {
          res.ret_total += 1
          res.ret_skip += 1
        }
        Some("assert_trap") => {
          res.trap_total += 1
          res.trap_skip += 1
        }
        _ => ()
      }
    }
    return (res, None)
  }

  let mod_id = "\{task.wast_name}_m\{task.mod_idx}"
  let cfg : @w2m.TranspileConfig = {
    ..@w2m.TranspileConfig::default("spec/\{mod_id}"),
    external_data_threshold: 2147483647,
  }
  let out = @w2m.transpile(m, cfg) catch {
    @w2m.TranspileError(msg) => {
      res.error = Some("TranspileError: " + msg)
      for c in task.commands {
        match json_get_string(c, "type") {
          Some("assert_return") => {
            res.ret_total += 1
            res.ret_fail += 1
          }
          Some("assert_trap") => res.trap_total += 1
          _ => ()
        }
      }
      return (res, None)
    }
  }
  res.transpile_ok = true

  let out_dir = @common.path_join(work_root, mod_id)
  let _ = @sys.mkdir_p(out_dir)
  for f in out.files {
    let fpath = @common.path_join(out_dir, f.path)
    let _ = @sys.write_text(fpath, f.content)
  }

  let has_state = m.tables.length() > 0 ||
    m.memories.length() > 0 ||
    m.globals.length() > 0
  let export_map = build_export_map(m.exports)

  let lines : Array[String] = [
    "///|", "test \"spec_returns\" {", "  let m = Module::new()", "  ignore(m)",
    "  let fails : Array[String] = []",
  ]
  let prior_calls : Array[String] = []
  let trap_tests : Array[String] = []
  let mut ret_idx = 0
  let mut trap_idx = 0

  for c in task.commands {
    let ctype = match json_get_string(c, "type") {
      Some(s) => s
      None => continue
    }
    let line_no = json_get_int(c, "line")
    let act = match json_obj_get(c, "action") {
      Some(Object(a)) => a
      _ => continue
    }
    if json_get_string(act, "module") is Some(_) {
      if ctype == "assert_return" {
        res.ret_total += 1
        res.ret_skip += 1
      } else if ctype == "assert_trap" {
        res.trap_total += 1
        res.trap_skip += 1
      }
      continue
    }
    let field = match json_get_string(act, "field") {
      Some(s) => s
      None => ""
    }
    let mname = match export_map.get(field) {
      Some(n) => n
      None => {
        if ctype == "assert_return" {
          res.ret_total += 1
          res.ret_skip += 1
        } else if ctype == "assert_trap" {
          res.trap_total += 1
          res.trap_skip += 1
        }
        continue
      }
    }

    let atype = match json_get_string(act, "type") {
      Some(s) => s
      None => continue
    }
    let call_expr = if atype == "invoke" {
      let raw_args = json_get_array(act, "args")
      let fmt_args : Array[String] = []
      let mut bad_arg = false
      for a in raw_args {
        match fmt_arg(a) {
          Some(s) => fmt_args.push(s)
          None => {
            bad_arg = true
            break
          }
        }
      }
      if bad_arg {
        if ctype == "assert_return" {
          res.ret_total += 1
          res.ret_skip += 1
        } else if ctype == "assert_trap" {
          res.trap_total += 1
          res.trap_skip += 1
        }
        continue
      }
      let joined = @common.join_strings(fmt_args, ", ")
      "m.\{mname}(\{joined})"
    } else if atype == "get" {
      "m.\{mname}()"
    } else {
      continue
    }

    if ctype == "action" {
      lines.push("  ignore(\{call_expr})")
      if has_state {
        prior_calls.push("  ignore(\{call_expr})")
      }
    } else if ctype == "assert_return" {
      res.ret_total += 1
      let expected = json_get_array(c, "expected")
      if expected.length() == 0 {
        lines.push("  \{call_expr}")
        if has_state {
          prior_calls.push("  \{call_expr}")
        }
      } else if expected.length() == 1 {
        let vname = "_r\{ret_idx}"
        match fmt_check(vname, expected[0]) {
          None => {
            res.ret_skip += 1
            res.ret_total -= 1
            continue
          }
          Some(chk) => {
            lines.push("  let \{vname} = \{call_expr}")
            lines.push("  if !\{chk} { fails.push(\"L\{line_no}:\{mname}\") }")
            if has_state {
              prior_calls.push("  ignore(\{call_expr})")
            }
          }
        }
      } else {
        let vnames : Array[String] = []
        let chks : Array[String] = []
        let mut bad_chk = false
        for k = 0; k < expected.length(); k = k + 1 {
          let vn = "_r\{ret_idx}_\{k}"
          vnames.push(vn)
          match fmt_check(vn, expected[k]) {
            Some(chk) => chks.push(chk)
            None => {
              bad_chk = true
              break
            }
          }
        }
        if bad_chk {
          res.ret_skip += 1
          res.ret_total -= 1
          continue
        }
        let v_csv = @common.join_strings(vnames, ", ")
        let cond = @common.join_strings(chks, " && ")
        lines.push("  let (\{v_csv}) = \{call_expr}")
        lines.push("  if !(\{cond}) { fails.push(\"L\{line_no}:\{mname}\") }")
        if has_state {
          prior_calls.push("  ignore(\{call_expr})")
        }
      }
      ret_idx += 1
    } else if ctype == "assert_trap" {
      res.trap_total += 1
      let tlines : Array[String] = [
        "///|",
        "test \"panic trap_\{trap_idx}_L\{line_no}\" {",
        "  let m = Module::new()",
      ]
      if has_state && prior_calls.length() <= 100 {
        for pc in prior_calls {
          tlines.push(pc)
        }
      }
      tlines.push("  ignore(\{call_expr})")
      tlines.push("}")
      trap_tests.push(@common.join_strings(tlines, "\n"))
      trap_idx += 1
    }
  }

  lines.push("  if fails.length() > 0 {")
  lines.push("    let sb = StringBuilder()")
  lines.push(
    "    sb.write_string(\"SPEC_FAILS=\" + fails.length().to_string() + \":\")",
  )
  lines.push("    for i = 0; i < fails.length() && i < 8; i = i + 1 {")
  lines.push("      if i > 0 { sb.write_string(\",\") }")
  lines.push("      sb.write_string(fails[i])")
  lines.push("    }")
  lines.push("    fail(sb.to_string())")
  lines.push("  }")
  lines.push("}")

  let test_code = @common.join_strings(lines, "\n") +
    "\n\n" +
    @common.join_strings(trap_tests, "\n\n") +
    "\n"
  let test_path = @common.path_join(out_dir, "boot/spec_test.mbt")
  let _ = @sys.write_text(test_path, test_code)

  (res, Some({ res, out_dir, }))
}

///|
fn finish_job(rjob : RunningJob) -> Unit {
  let res = rjob.job.res
  let stdout = if @sys.is_file(rjob.out_log) {
    @sys.read_text(rjob.out_log)
  } else {
    ""
  }
  let stderr = if @sys.is_file(rjob.err_log) {
    @sys.read_text(rjob.err_log)
  } else {
    ""
  }
  let combined = stdout + "\n" + stderr
  let _ = @sys.remove_dir_all(rjob.job.out_dir)

  let active_ret = res.ret_total - res.ret_skip
  let active_trap = res.trap_total - res.trap_skip

  match parse_total_tests(combined) {
    None => {
      res.compile_ok = false
      res.error = Some(classify_compile_error(combined))
      res.ret_fail = active_ret
      return
    }
    Some((_, _, failed_t)) => {
      res.compile_ok = true
      match parse_spec_fails(combined) {
        Some((nf, samples)) => {
          res.ret_fail = nf
          res.ret_pass = if active_ret > nf { active_ret - nf } else { 0 }
          for s in samples {
            res.fail_samples.push(s)
          }
        }
        None =>
          if combined.contains("spec_returns failed") {
            res.ret_fail = active_ret
            res.ret_pass = 0
            res.fail_samples.push("runtime trap/crash in spec_returns")
          } else {
            res.ret_pass = active_ret
            res.ret_fail = 0
          }
      }
      let ret_test_failed = if res.ret_fail > 0 { 1 } else { 0 }
      let mut trap_failed = failed_t - ret_test_failed
      if trap_failed < 0 {
        trap_failed = 0
      }
      if trap_failed > active_trap {
        trap_failed = active_trap
      }
      res.trap_pass = active_trap - trap_failed
    }
  }
}

///|
fn check_negative_modules(paths : Array[String]) -> (Int32, Int32) {
  let mut passed = 0
  let mut failed = 0
  for i = 0; i < paths.length(); i = i + 1 {
    let raw = @sys.read_file(paths[i])
    let ok = try {
      let m = @w2m.decode(raw)
      let cfg : @w2m.TranspileConfig = {
        ..@w2m.TranspileConfig::default("spec/neg_\{i}"),
        external_data_threshold: 2147483647,
      }
      let _ = @w2m.transpile(m, cfg)
      true
    } catch {
      _ => false
    }
    if !ok {
      passed += 1
    } else {
      failed += 1
    }
  }
  (passed, failed)
}

///|
fn format_pct(num : Int32, den : Int32) -> String {
  if den <= 0 {
    return "0.0%"
  }
  let tenths = (num.to_int64() * 1000L + den.to_int64() / 2L) / den.to_int64()
  let whole = tenths / 10L
  let frac = tenths % 10L
  "\{whole}.\{frac}%"
}

///|
fn escape_json_str(s : String) -> String {
  let sb = StringBuilder(capacity=s.length() + 4)
  sb.write_char('"')
  for ch in s {
    if ch == '"' {
      sb.write_string("\\\"")
    } else if ch == '\\' {
      sb.write_string("\\\\")
    } else if ch == '\n' {
      sb.write_string("\\n")
    } else if ch == '\r' {
      sb.write_string("\\r")
    } else if ch == '\t' {
      sb.write_string("\\t")
    } else {
      sb.write_char(ch)
    }
  }
  sb.write_char('"')
  sb.to_string()
}

///|
fn main {
  let raw_args = @env.args()
  let cli_args : Array[String] = []
  for i = 1; i < raw_args.length(); i = i + 1 {
    cli_args.push(raw_args[i])
  }
  let args = match parse_args(cli_args) {
    Ok(a) => a
    Err(msg) => {
      println(msg)
      print_usage()
      @env.exit(1)
    }
  }
  if args.show_help {
    print_usage()
    return
  }

  let t0 = @sys.now_ms()
  let filter_set : Map[String, Bool] = Map([])
  for f in args.filter {
    filter_set[f] = true
  }

  let json_entries : Array[(String, String, String)] = []
  for sub in @sys.list_dir(args.spec_json_dir) {
    let subdir = @common.path_join(args.spec_json_dir, sub)
    if !@sys.is_dir(subdir) {
      continue
    }
    for fname in @sys.list_dir(subdir) {
      if !fname.has_suffix(".json") {
        continue
      }
      let chars = fname.to_array()
      let wast_name = @common.slice_chars(chars, 0, chars.length() - 5)
      if filter_set.length() > 0 && !filter_set.contains(wast_name) {
        continue
      }
      json_entries.push((wast_name, subdir, @common.path_join(subdir, fname)))
    }
  }

  let tasks : Array[ModuleTask] = []
  let neg_malformed : Array[String] = []
  let neg_invalid : Array[String] = []

  for entry in json_entries {
    let (wast_name, jdir, jpath) = entry
    let raw_text = @sys.read_text(jpath)
    let parsed = @json.parse(raw_text) catch {
      e => {
        println("warning: failed to parse \{jpath}: \{e}")
        continue
      }
    }
    let cmds = match parsed {
      Object(root) => json_get_array(root, "commands")
      _ => []
    }
    let mut cur_mod : String? = None
    let mut cur_cmds : Array[Map[String, Json]] = []
    let mut mod_idx = 0

    for item in cmds {
      let c = match item {
        Object(o) => o
        _ => continue
      }
      let ct = match json_get_string(c, "type") {
        Some(s) => s
        None => continue
      }
      if ct == "module" {
        match cur_mod {
          Some(mp) =>
            if cur_cmds.length() > 0 {
              tasks.push({
                wast_name,
                mod_idx,
                wasm_path: mp,
                commands: cur_cmds,
              })
              mod_idx += 1
            }
          None => ()
        }
        let mtype = match json_get_string(c, "module_type") {
          Some(s) => s
          None => "binary"
        }
        if mtype == "binary" {
          match json_get_string(c, "filename") {
            Some(fn_name) => {
              cur_mod = Some(@common.path_join(jdir, fn_name))
              cur_cmds = []
            }
            None => {
              cur_mod = None
              cur_cmds = []
            }
          }
        } else {
          cur_mod = None
          cur_cmds = []
        }
      } else if ct == "assert_return" || ct == "assert_trap" || ct == "action" {
        if cur_mod is Some(_) {
          cur_cmds.push(c)
        }
      } else if ct == "assert_malformed" {
        if json_get_string(c, "module_type") == Some("binary") {
          match json_get_string(c, "filename") {
            Some(fn_name) =>
              neg_malformed.push(@common.path_join(jdir, fn_name))
            None => ()
          }
        }
      } else if ct == "assert_invalid" {
        let mtype = match json_get_string(c, "module_type") {
          Some(s) => s
          None => "binary"
        }
        if mtype == "binary" {
          match json_get_string(c, "filename") {
            Some(fn_name) => neg_invalid.push(@common.path_join(jdir, fn_name))
            None => ()
          }
        }
      }
    }
    match cur_mod {
      Some(mp) =>
        if cur_cmds.length() > 0 {
          tasks.push({ wast_name, mod_idx, wasm_path: mp, commands: cur_cmds, })
        }
      None => ()
    }
  }

  println(
    "Running \{tasks.length()} module blocks across \{json_entries.length()} .wast files (target=\{args.target}, jobs=\{args.jobs})...",
  )

  let work_root = @sys.mkdtemp("w2m_spec_")
  let log_dir = @common.path_join(work_root, "_logs")
  let _ = @sys.mkdir_p(log_dir)

  let results : Array[ModuleResult] = []
  let pending : Array[PendingTestJob] = []

  for task in tasks {
    let (res, job_opt) = prepare_module_job(task, work_root)
    results.push(res)
    match job_opt {
      Some(j) => pending.push(j)
      None => ()
    }
  }

  // Run `moon test --target <target>` in parallel using spawn_cmd / wait_any
  let active : Map[Int64, RunningJob] = Map([])
  let mut next_idx = 0
  while next_idx < pending.length() || active.length() > 0 {
    while next_idx < pending.length() && active.length() < args.jobs {
      let job = pending[next_idx]
      let jid = next_idx
      next_idx += 1
      let out_log = @common.path_join(log_dir, "job_\{jid}.out")
      let err_log = @common.path_join(log_dir, "job_\{jid}.err")
      let pid = @sys.spawn_cmd(
        ["moon", "test", "--target", args.target],
        job.out_dir,
        out_log,
        err_log,
      )
      if pid <= 0L {
        job.res.compile_ok = false
        job.res.error = Some("failed to spawn moon test")
        job.res.ret_fail = job.res.ret_total - job.res.ret_skip
        let _ = @sys.remove_dir_all(job.out_dir)
      } else {
        active[pid] = { job, out_log, err_log, }
      }
    }
    if active.length() > 0 {
      let (pid, _) = @sys.wait_any()
      match active.get(pid) {
        Some(rjob) => {
          active.remove(pid)
          finish_job(rjob)
        }
        None => ()
      }
    }
  }

  let mut neg_m_pass = 0
  let mut neg_m_fail = 0
  let mut neg_i_pass = 0
  let mut neg_i_fail = 0
  if args.check_negative {
    let (mp, mf) = check_negative_modules(neg_malformed)
    let (ip, inf) = check_negative_modules(neg_invalid)
    neg_m_pass = mp
    neg_m_fail = mf
    neg_i_pass = ip
    neg_i_fail = inf
  }

  let _ = @sys.remove_dir_all(work_root)
  let elapsed_ms = @sys.now_ms() - t0

  // Aggregate totals
  let mut mods_total = 0
  let mut mods_skipped = 0
  let mut mods_transpile_ok = 0
  let mut mods_compile_ok = 0
  let mut ret_total = 0
  let mut ret_pass = 0
  let mut ret_skip = 0
  let mut trap_total = 0
  let mut trap_pass = 0
  let mut trap_skip = 0
  let error_counts : Map[String, Int32] = Map([])

  for r in results {
    mods_total += 1
    if r.skipped_reason is Some(_) {
      mods_skipped += 1
    }
    if r.transpile_ok {
      mods_transpile_ok += 1
    }
    if r.compile_ok {
      mods_compile_ok += 1
    }
    ret_total += r.ret_total
    ret_pass += r.ret_pass
    ret_skip += r.ret_skip
    trap_total += r.trap_total
    trap_pass += r.trap_pass
    trap_skip += r.trap_skip
    match r.error {
      Some(err) => {
        let prev = match error_counts.get(err) {
          Some(c) => c
          None => 0
        }
        error_counts[err] = prev + 1
      }
      None => ()
    }
  }

  let runnable = mods_total - mods_skipped
  let active_ret = ret_total - ret_skip
  let active_trap = trap_total - trap_skip
  let active_all = active_ret + active_trap
  let pass_all = ret_pass + trap_pass

  println("")
  println("=== SUMMARY ===")
  println("Elapsed: \{@common.format_elapsed_ms(elapsed_ms)}")
  println(
    "Modules: \{mods_total} total, \{mods_skipped} skipped (linking/imports), \{runnable} runnable",
  )
  if runnable > 0 {
    println(
      "  Transpile OK: \{mods_transpile_ok}/\{runnable} (\{format_pct(mods_transpile_ok, runnable)})",
    )
    println(
      "  Compile OK:   \{mods_compile_ok}/\{runnable} (\{format_pct(mods_compile_ok, runnable)})",
    )
  }
  if active_ret > 0 {
    println(
      "assert_return: \{ret_pass}/\{active_ret} (\{format_pct(ret_pass, active_ret)}) [skipped: \{ret_skip}]",
    )
  }
  if active_trap > 0 {
    println(
      "assert_trap:   \{trap_pass}/\{active_trap} (\{format_pct(trap_pass, active_trap)}) [skipped: \{trap_skip}]",
    )
  }
  if active_all > 0 {
    println(
      "OVERALL EXEC:  \{pass_all}/\{active_all} (\{format_pct(pass_all, active_all)})",
    )
  }
  if args.check_negative {
    let mt = neg_m_pass + neg_m_fail
    let it = neg_i_pass + neg_i_fail
    if mt > 0 {
      println(
        "assert_malformed (bin): \{neg_m_pass}/\{mt} (\{format_pct(neg_m_pass, mt)})",
      )
    }
    if it > 0 {
      println(
        "assert_invalid:         \{neg_i_pass}/\{it} (\{format_pct(neg_i_pass, it)})",
      )
    }
  }

  let err_list : Array[(String, Int32)] = []
  error_counts.each(fn(k, v) { err_list.push((k, v)) })
  err_list.sort_by(fn(a, b) { b.1.compare(a.1) })
  println("")
  println("Top module errors:")
  let max_err = if err_list.length() < 15 { err_list.length() } else { 15 }
  for i = 0; i < max_err; i = i + 1 {
    let (err, cnt) = err_list[i]
    println("  \{cnt}x  \{err}")
  }

  if args.out_json.length() > 0 {
    let sb = StringBuilder()
    sb.write_string("{\n")
    sb.write_string("  \"elapsed_ms\": \{elapsed_ms},\n")
    sb.write_string("  \"mods_total\": \{mods_total},\n")
    sb.write_string("  \"mods_skipped\": \{mods_skipped},\n")
    sb.write_string("  \"transpile_ok\": \{mods_transpile_ok},\n")
    sb.write_string("  \"compile_ok\": \{mods_compile_ok},\n")
    sb.write_string("  \"ret_pass\": \{ret_pass},\n")
    sb.write_string("  \"ret_active\": \{active_ret},\n")
    sb.write_string("  \"ret_skip\": \{ret_skip},\n")
    sb.write_string("  \"trap_pass\": \{trap_pass},\n")
    sb.write_string("  \"trap_active\": \{active_trap},\n")
    sb.write_string("  \"trap_skip\": \{trap_skip},\n")
    sb.write_string("  \"errors\": [\n")
    for i = 0; i < err_list.length(); i = i + 1 {
      let (err, cnt) = err_list[i]
      let comma = if i + 1 < err_list.length() { "," } else { "" }
      sb.write_string(
        "    {\"error\": \{escape_json_str(err)}, \"count\": \{cnt}}\{comma}\n",
      )
    }
    sb.write_string("  ]\n")
    sb.write_string("}\n")
    let _ = @sys.write_text(args.out_json, sb.to_string())
  }
}
