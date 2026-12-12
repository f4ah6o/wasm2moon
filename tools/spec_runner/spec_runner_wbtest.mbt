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
