///|
test "pure moonbit quickjs eval, hostLog, and libc overrides" {
  let js = @quickjs.QuickJS::new()

  // 1. Basic ES2023 expressions & JSON
  assert_eq(js.eval("1 + 2 * 21"), Ok("43"))
  assert_eq(js.eval("JSON.stringify([1, 2, 3].map(x => x * x))"), Ok("[1,4,9]"))

  // 2. Host callback from JS into MoonBit
  assert_eq(js.eval("hostLog('hello from QuickJS!'); 'done'"), Ok("done"))
  assert_eq(js.take_logs(), ["hello from QuickJS!"])

  // 3. Exception handling
  let err_res = js.eval("throw new TypeError('boom')")
  assert_true(err_res is Err(_))

  // 4. Verify C memcpy/memset calls inside QuickJS were intercepted by Pure MoonBit overrides
  let stats = js.override_stats()
  assert_true(stats.memcpy_calls > 0)
  assert_true(stats.memset_calls > 0)
}

///|
test "quickjs sparse snapshot rollback and cold-start-free VM fork" {
  // Boot one VM and evaluate a stateful JS prelude
  let js1 = @quickjs.QuickJS::new()
  assert_eq(
    js1.eval(
      "let count = 10; function inc(n) { count += n; return count; } function fib(n) { let a = 0, b = 1; for (let i = 0; i < n; i++) { const t = a + b; a = b; b = t; } return a; } inc(5)",
    ),
    Ok("15"),
  )

  // Serialize VM state to sparse W2MS binary bytes
  let snap = js1.snapshot()
  assert_true(snap.length() > 12)
  assert_eq(snap[0], b'\x57') // 'W'
  assert_eq(snap[1], b'\x32') // '2'
  assert_eq(snap[2], b'\x4D') // 'M'
  assert_eq(snap[3], b'\x53') // 'S'

  // Invalid snapshot bytes are cleanly rejected
  assert_true(@quickjs.QuickJS::from_snapshot(b"not-a-snapshot") is None)
  assert_false(js1.restore(b"not-a-snapshot"))

  // Fork a brand-new independent VM directly from the snapshot (no qjs_init / prelude eval)
  let js2 = match @quickjs.QuickJS::from_snapshot(snap) {
    Some(vm) => vm
    None => abort("expected valid snapshot")
  }

  // Diverge state in js1 and js2 independently
  assert_eq(js1.eval("inc(100)"), Ok("115"))
  assert_eq(js2.eval("inc(1)"), Ok("16"))
  assert_eq(js2.eval("fib(10)"), Ok("55"))
  assert_eq(js1.eval("count"), Ok("115"))
  assert_eq(js2.eval("count"), Ok("16"))

  // Time-travel rollback js1 back to the snapshot (count = 15)
  assert_true(js1.restore(snap))
  assert_eq(js1.eval("count"), Ok("15"))
  assert_eq(js1.eval("inc(2)"), Ok("17"))
  // js2 remains unaffected
  assert_eq(js2.eval("count"), Ok("16"))
}
