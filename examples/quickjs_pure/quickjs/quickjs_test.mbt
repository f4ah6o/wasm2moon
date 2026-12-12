///|
test "pure moonbit quickjs eval, hostLog, and VM snapshot/restore" {
  let js = @quickjs.QuickJS::new()

  // 1. Basic ES2023 expressions & JSON
  assert_eq(js.eval("1 + 2 * 21"), Ok("43"))
  assert_eq(
    js.eval("JSON.stringify([1, 2, 3].map(x => x * x))"),
    Ok("[1,4,9]"),
  )

  // 2. Host callback from JS into MoonBit
  assert_eq(js.eval("hostLog('hello from QuickJS!'); 'done'"), Ok("done"))
  assert_eq(js.take_logs(), ["hello from QuickJS!"])

  // 3. Exception handling
  let err_res = js.eval("throw new TypeError('boom')")
  assert_true(err_res is Err(_))

  // 4. Stateful VM + sparse binary Snapshot / Restore (time-travel!)
  assert_eq(
    js.eval("let count = 10; function inc(n) { count += n; return count; } inc(5)"),
    Ok("15"),
  )
  let snap = js.snapshot()
  assert_true(snap.length() > 0)

  // Mutate JS heap state after snapshot
  assert_eq(js.eval("inc(100)"), Ok("115"))
  assert_eq(js.eval("count"), Ok("115"))

  // Restore snapshot -> JS heap rolls back to count = 15!
  assert_true(js.restore(snap))
  assert_eq(js.eval("count"), Ok("15"))
  assert_eq(js.eval("inc(1)"), Ok("16"))
}
