///|
test "parse_args supports batch, both target, threshold, baseline, and diff flags" {
  let res = parse_args([
    "--spec-json-dir", "/tmp/s", "--target", "both", "--filter", "i32, memory", "--jobs",
    "4", "--batch-size", "16", "--external-data-threshold", "0", "--fail-on-target-diff",
    "--baseline", "base.json", "--write-baseline", "out_base.json",
  ])
  match res {
    Ok(a) => {
      assert_eq(a.spec_json_dir, "/tmp/s")
      assert_eq(a.target, "both")
      assert_eq(a.filter, ["i32", "memory"])
      assert_eq(a.jobs, 4)
      assert_eq(a.batch_size, 16)
      assert_eq(a.external_data_threshold, 0)
      assert_eq(a.fail_on_target_diff, true)
      assert_eq(a.baseline, "base.json")
      assert_eq(a.write_baseline, "out_base.json")
    }
    Err(msg) => fail("unexpected error: \{msg}")
  }
}

///|
test "pkg_safe_name normalizes hyphens and leading digits" {
  assert_eq(pkg_safe_name("inline-module_m0"), "inline_module_m0")
  assert_eq(pkg_safe_name("123mod"), "m_123mod")
  assert_eq(pkg_safe_name(""), "m")
}

///|
test "apply_batch_output parses per-module return and trap failures" {
  let r1 = ModuleResult::new("m_ok_m0")
  r1.ret_total = 10
  r1.trap_total = 2
  let r2 = ModuleResult::new("m_bad_m0")
  r2.ret_total = 5
  r2.trap_total = 3
  let combined =
    #|[spec/batch_0] test m_bad_m0/boot/spec_test.mbt:2 ("spec_returns__m_bad_m0") failed: FAILED: SPEC_FAILS[m_bad_m0]=2:L10:add,L12:sub
    #|[spec/batch_0] test m_bad_m0/boot/spec_test.mbt:9 ("panic trap__m_bad_m0__1_L20") failed: panic is expected
    #|Total tests: 7, passed: 5, failed: 2.
  let ok = apply_batch_output(combined, [r1, r2])
  assert_eq(ok, true)
  assert_eq(r1.compile_ok, true)
  assert_eq(r1.ret_pass, 10)
  assert_eq(r1.ret_fail, 0)
  assert_eq(r1.trap_pass, 2)
  assert_eq(r2.compile_ok, true)
  assert_eq(r2.ret_pass, 3)
  assert_eq(r2.ret_fail, 2)
  assert_eq(r2.trap_pass, 2)
  assert_eq(r2.fail_samples, ["L10:add", "L12:sub"])
}

///|
test "diff_target_reports detects divergences between js and native" {
  let j1 = ModuleResult::new("i32_m0")
  j1.compile_ok = true
  j1.ret_total = 10
  j1.ret_pass = 10
  let n1 = ModuleResult::new("i32_m0")
  n1.compile_ok = true
  n1.ret_total = 10
  n1.ret_pass = 9
  let diffs = diff_target_reports(
    { target: "js", results: [j1], elapsed_ms: 0L, },
    { target: "native", results: [n1], elapsed_ms: 0L, },
  )
  assert_eq(diffs.length(), 1)
  assert_true(diffs[0].contains("i32_m0"))
}

///|
test "check_baseline_ratchet flags regressions and reports improvements" {
  let baseline =
    #|{
    #|  "target": "js",
    #|  "targets": {
    #|    "js": {
    #|      "modules": {
    #|        "a_m0": {"compile_ok": true, "skipped": false, "ret_pass": 10, "ret_active": 10, "trap_pass": 2, "trap_active": 2},
    #|        "b_m0": {"compile_ok": true, "skipped": false, "ret_pass": 5, "ret_active": 6, "trap_pass": 1, "trap_active": 1}
    #|      }
    #|    }
    #|  }
    #|}
  let ra = ModuleResult::new("a_m0")
  ra.compile_ok = true
  ra.ret_pass = 9
  ra.trap_pass = 2
  let rb = ModuleResult::new("b_m0")
  rb.compile_ok = true
  rb.ret_pass = 6
  rb.trap_pass = 1
  match
    check_baseline_ratchet(baseline, [
      { target: "js", results: [ra, rb], elapsed_ms: 0L, },
    ]) {
    Ok((regs, imps)) => {
      assert_eq(regs.length(), 1)
      assert_true(regs[0].contains("a_m0"))
      assert_eq(imps.length(), 1)
      assert_true(imps[0].contains("b_m0"))
    }
    Err(e) => fail("unexpected error: \{e}")
  }
}

///|
test "parse_args supports --strict-f32-snan flag" {
  match parse_args([]) {
    Ok(a) => assert_eq(a.strict_f32_snan, false)
    Err(msg) => fail("unexpected error: \{msg}")
  }
  match parse_args(["--strict-f32-snan"]) {
    Ok(a) => assert_eq(a.strict_f32_snan, true)
    Err(msg) => fail("unexpected error: \{msg}")
  }
}

///|
test "is_f32_snan classifies binary32 signaling NaNs accurately" {
  assert_eq(is_f32_snan(0x7FA00000), true) // +nan:0x200000
  assert_eq(is_f32_snan(-6291456), true) // -nan:0x200000 (0xFFA00000)
  assert_eq(is_f32_snan(0x7F820304), true) // +nan:0x20304
  assert_eq(is_f32_snan(0x7FC00000), false) // canonical qNaN
  assert_eq(is_f32_snan(-4194304), false) // -qNaN (0xFFC00000)
  assert_eq(is_f32_snan(0x7F800000), false) // +inf
  assert_eq(is_f32_snan(-8388608), false) // -inf (0xFF800000)
  assert_eq(is_f32_snan(0x3F800000), false) // 1.0f
}

///|
test "fmt_check handles host f32 sNaN quieting only for sNaN and respects strict mode" {
  let f32_snan = Json::object({
    "type": Json::string("f32"),
    "value": Json::string("2141192192"), // 0x7FA00000
  })
  let f32_qnan = Json::object({
    "type": Json::string("f32"),
    "value": Json::string("2143289344"), // 0x7FC00000
  })
  let i32_snan = Json::object({
    "type": Json::string("i32"),
    "value": Json::string("2141192192"), // 0x7FA00000
  })

  // Default mode: f32 sNaN allows host quieting (0x7FA00000 -> 0x7FE00000 = 2145386496)
  match fmt_check("v", f32_snan, [], false) {
    Some(chk) => {
      assert_true(chk.contains("_host_quiets_f32_snan"))
      assert_true(chk.contains("2145386496"))
    }
    None => fail("expected check")
  }
  // Strict mode: no quieting fallback
  match fmt_check("v", f32_snan, [], true) {
    Some(chk) => assert_eq(chk, "(v.reinterpret_as_int() == 2141192192)")
    None => fail("expected check")
  }
  // qNaN: never uses quieting fallback
  match fmt_check("v", f32_qnan, [], false) {
    Some(chk) => assert_eq(chk, "(v.reinterpret_as_int() == 2143289344)")
    None => fail("expected check")
  }
  // i32 expected with matching f32 sNaN arg (e.g., i32.reinterpret_f32)
  match fmt_check("v", i32_snan, [f32_snan], false) {
    Some(chk) => {
      assert_true(chk.contains("_host_quiets_f32_snan"))
      assert_true(chk.contains("2145386496"))
    }
    None => fail("expected check")
  }
  // i32 expected without matching f32 sNaN arg stays strictly bit-exact
  match fmt_check("v", i32_snan, [], false) {
    Some(chk) => assert_eq(chk, "(v == 2141192192)")
    None => fail("expected check")
  }
}
