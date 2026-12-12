///|
/// Helper to build a valid minimal Wasm binary from raw section bytes.
fn make_wasm(sections : Array[(Int32, Array[Int32])]) -> Bytes {
  let out : Array[Byte] = [
    b'\x00', b'\x61', b'\x73', b'\x6D', b'\x01', b'\x00', b'\x00', b'\x00',
  ]
  for sec in sections {
    let (id, payload) = sec
    out.push(id.to_byte())
    // encode length as uleb128
    let mut n = payload.length()
    while true {
      let mut b = n & 0x7F
      n = n >> 7
      if n != 0 {
        b = b | 0x80
      }
      out.push(b.to_byte())
      if n == 0 {
        break
      }
    }
    for v in payload {
      out.push(v.to_byte())
    }
  }
  Bytes::from_array(out)
}

///|
fn find_file(
  files : Array[@wasm2moon.GeneratedFile],
  suffix : String,
) -> String? {
  for f in files {
    if f.path.has_suffix(suffix) {
      return Some(f.content)
    }
  }
  None
}

///|
test "decode and transpile fib + memory + br_table + call_indirect + host import" {
  let type_sec = [
    2, // 2 types
     0x60, 1, 0x7F, 1, 0x7F, // type 0: (i32) -> (i32)
     0x60, 2, 0x7F, 0x7F, 1, 0x7F, // type 1: (i32, i32) -> (i32)
  ]
  let import_sec = [
    1, // 1 import: "env"."host_add" func type 1
     3, 0x65, 0x6E, 0x76, // "env"
     8, 0x68, 0x6F, 0x73, 0x74, 0x5F, 0x61, 0x64, 0x64, // "host_add"
     0x00, 1,
  ]
  let func_sec = [3, 0, 1, 1] // def 0: type 0, def 1: type 1, def 2: type 1
  let table_sec = [1, 0x70, 0x00, 2] // 1 funcref table, min 2
  let mem_sec = [1, 0x00, 1] // 1 memory, min 1 page
  let export_sec = [
    4, 3, 0x66, 0x69, 0x62, 0x00, 1, // "fib" -> func 1
     7, 0x6D, 0x65, 0x6D, 0x5F, 0x73, 0x75, 0x6D, 0x00, 2, // "mem_sum" -> func 2
     8, 0x64, 0x69, 0x73, 0x70, 0x61, 0x74, 0x63, 0x68, 0x00, 3, // "dispatch" -> func 3
     6, 0x6D, 0x65, 0x6D, 0x6F, 0x72, 0x79, 0x02, 0, // "memory" -> mem 0
  ]
  let elem_sec = [
    1, 0, 0x41, 0, 0x0B, // active table 0 offset 0
     2, 1, 1, // [func 1, func 1]
  ]

  let fib_body = [
    1, 3, 0x7F, // 1 decl: 3 x i32
     0x41, 0, 0x21, 1, 0x41, 1, 0x21, 2, 0x02, 0x40, 0x03, 0x40, 0x20, 0, 0x45, 0x0D,
    1, 0x20, 1, 0x20, 2, 0x6A, 0x21, 3, 0x20, 2, 0x21, 1, 0x20, 3, 0x21, 2, 0x20,
    0, 0x41, 1, 0x6B, 0x21, 0, 0x0C, 0, 0x0B, 0x0B, 0x20, 1, 0x0B,
  ]

  let mem_sum_body = [
    1, 2, 0x7F, 0x02, 0x40, 0x03, 0x40, 0x20, 3, 0x20, 1, 0x4E, 0x0D, 1, 0x20, 2,
    0x20, 0, 0x20, 3, 0x41, 2, 0x74, 0x6A, 0x28, 2, 0, 0x10, 0, 0x21, 2, 0x20, 3,
    0x41, 1, 0x6A, 0x21, 3, 0x0C, 0, 0x0B, 0x0B, 0x20, 2, 0x0B,
  ]

  let dispatch_body = [
    0, 0x02, 0x40, 0x02, 0x40, 0x02, 0x40, 0x20, 0, 0x0E, 2, 0, 1, 2, 0x0B, 0x20,
    1, 0x41, 0, 0x11, 0, 0, 0x0F, 0x0B, 0x20, 1, 0x41, 2, 0x6C, 0x0F, 0x0B, 0x20,
    1, 0x41, 0xE4, 0x00, 0x6A, 0x0B,
  ]

  let code_sec : Array[Int32] = [3]
  for body in [fib_body, mem_sum_body, dispatch_body] {
    code_sec.push(body.length())
    for b in body {
      code_sec.push(b)
    }
  }

  let data_sec = [
    1, 0, 0x41, 0, 0x0B, 12, 10, 0, 0, 0, 20, 0, 0, 0, 12, 0, 0, 0,
  ]

  let wasm = make_wasm([
    (1, type_sec),
    (2, import_sec),
    (3, func_sec),
    (4, table_sec),
    (5, mem_sec),
    (7, export_sec),
    (9, elem_sec),
    (10, code_sec),
    (11, data_sec),
  ])

  let m = @wasm2moon.decode(wasm)
  assert_eq(m.types.length(), 2)
  assert_eq(m.codes.length(), 3)
  assert_eq(m.exports.length(), 4)

  let cfg : @wasm2moon.TranspileConfig = {
    mod_name: "test/demo",
    chunk_size: 1,
    external_data_threshold: 65536,
    enable_dce: true,
    override_funcs: [],
    drop_overridden_bodies: false,
  }
  let out = @wasm2moon.transpile(m, cfg)
  assert_eq(out.stats.num_chunks, 3)
  assert_eq(out.stats.num_defined_funcs, 3)
  assert_eq(out.stats.num_imports, 1)
}

///|
test "dce drops unreachable defined functions" {
  let type_sec = [1, 0x60, 0, 1, 0x7F]
  let func_sec = [2, 0, 0]
  let export_sec = [1, 4, 0x6D, 0x61, 0x69, 0x6E, 0x00, 0]
  let f0 = [0, 0x41, 42, 0x0B]
  let f1 = [0, 0x41, 0xE3, 0x00, 0x0B]
  let code_sec : Array[Int32] = [2]
  for body in [f0, f1] {
    code_sec.push(body.length())
    for b in body {
      code_sec.push(b)
    }
  }
  let wasm = make_wasm([
    (1, type_sec),
    (3, func_sec),
    (7, export_sec),
    (10, code_sec),
  ])
  let m = @wasm2moon.decode(wasm)
  let out = @wasm2moon.transpile(
    m,
    @wasm2moon.TranspileConfig::default("test/dce"),
  )
  assert_eq(out.stats.num_defined_funcs, 1)
  assert_eq(out.stats.num_dropped_funcs, 1)
}

///|
test "br_if flushes pending stack values before branch condition" {
  // Regression test for the BrIf virtual-stack flush bug:
  // (func (export "f") (param $x i32) (param $c i32) (result i32)
  //   (block $b (result i32)
  //     (local.get $x)
  //     (i32.const 7)
  //     (i32.add)           ;; pending expression on virtual stack
  //     (local.get $c)
  //     (br_if $b)          ;; must flush (l_0 + 7) to s_i32_0 BEFORE `if s_i32_1 != 0`
  //     (i32.const 1)
  //     (i32.add)
  //   )
  // )
  let type_sec = [1, 0x60, 2, 0x7F, 0x7F, 1, 0x7F]
  let func_sec = [1, 0]
  let export_sec = [1, 1, 0x66, 0x00, 0]
  let f0 = [
    0, 0x02, 0x7F, 0x20, 0, 0x41, 7, 0x6A, 0x20, 1, 0x0D, 0, 0x41, 1, 0x6A, 0x0B,
    0x0B,
  ]
  let code_sec : Array[Int32] = [1, f0.length()]
  for b in f0 {
    code_sec.push(b)
  }
  let wasm = make_wasm([
    (1, type_sec),
    (3, func_sec),
    (7, export_sec),
    (10, code_sec),
  ])
  let m = @wasm2moon.decode(wasm)
  let out = @wasm2moon.transpile(
    m,
    @wasm2moon.TranspileConfig::default("test/br_if"),
  )
  let funcs = find_file(out.files, "chunk_000/funcs.mbt").unwrap()
  let flush_pos = funcs.find("s_i32_0 = (l_0 + (7))").unwrap()
  let if_pos = funcs.find("if s_i32_1 != 0").unwrap()
  assert_true(flush_pos < if_pos)
}

///|
test "if/else multi-value, i64 unsigned compare, sign-ext, and bulk-memory" {
  let type_sec = [
    3, 0x60, 2, 0x7E, 0x7E, 2, 0x7F, 0x7E, // type 0: (i64, i64) -> (i32, i64)
     0x60, 2, 0x7F, 0x7F, 1, 0x7F, // type 1: (i32, i32) -> (i32)
     0x60, 0, 2, 0x7F, 0x7E, // type 2: () -> (i32, i64)
  ]
  let func_sec = [2, 0, 1]
  let mem_sec = [1, 0x00, 1]
  let export_sec = [
    2, 2, 0x6D, 0x76, 0x00, 0, // "mv" -> func 0
     4, 0x62, 0x75, 0x6C, 0x6B, 0x00, 1, // "bulk" -> func 1
  ]

  let f0_mv = [
    0, 0x20, 0, 0x20, 1, 0x54, // i64.lt_u
     0x04, 0x02, // if (type 2: () -> (i32, i64))
     0x41, 0x7F, // i32.const -1
     0xC0, // i32.extend8_s
     0x20, 0, 0xC4, // i64.extend32_s
     0x05, // else
     0x41, 1, 0x20, 1, 0xC3, // i64.extend16_s
     0x0B, 0x0B,
  ]

  let f1_bulk = [
    0, 0x41, 0, 0x20, 0, 0x41, 64, 0xFC, 11, 0, // memory.fill(0, l0, 64)
     0x41, 64, 0x41, 0, 0x41, 64, 0xFC, 10, 0, 0, // memory.copy(64, 0, 64)
     0x3F, 0, // memory.size
     0x20, 1, 0x40, 0, // memory.grow(l1)
     0x6A, 0x0B,
  ]

  let code_sec : Array[Int32] = [2]
  for body in [f0_mv, f1_bulk] {
    code_sec.push(body.length())
    for b in body {
      code_sec.push(b)
    }
  }
  let wasm = make_wasm([
    (1, type_sec),
    (3, func_sec),
    (5, mem_sec),
    (7, export_sec),
    (10, code_sec),
  ])
  let m = @wasm2moon.decode(wasm)
  let out = @wasm2moon.transpile(
    m,
    @wasm2moon.TranspileConfig::default("test/features"),
  )
  let funcs = find_file(out.files, "chunk_000/funcs.mbt").unwrap()
  assert_true(funcs.contains("reinterpret_as_uint64() < "))
  assert_true(funcs.contains("@rt.i32_extend8_s("))
  assert_true(funcs.contains("@rt.i64_extend32_s("))
  assert_true(funcs.contains("rt.mem.fill("))
  assert_true(funcs.contains("rt.mem.copy("))
  assert_true(funcs.contains("rt.mem.grow("))
}

///|
test "external_data_threshold emits data.bin when exceeded" {
  let type_sec = [1, 0x60, 0, 0]
  let func_sec = [1, 0]
  let mem_sec = [1, 0x00, 1]
  let export_sec = [1, 4, 0x69, 0x6E, 0x69, 0x74, 0x00, 0]
  let f0 = [0, 0x0B]
  let code_sec : Array[Int32] = [1, f0.length()]
  for b in f0 {
    code_sec.push(b)
  }
  let data_sec = [
    1, 0, 0x41, 0, 0x0B, 16, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
  ]
  let wasm = make_wasm([
    (1, type_sec),
    (3, func_sec),
    (5, mem_sec),
    (7, export_sec),
    (10, code_sec),
    (11, data_sec),
  ])
  let m = @wasm2moon.decode(wasm)

  let cfg_ext : @wasm2moon.TranspileConfig = {
    mod_name: "test/extdata",
    chunk_size: 16,
    external_data_threshold: 8,
    enable_dce: true,
    override_funcs: [],
    drop_overridden_bodies: false,
  }
  let out_ext = @wasm2moon.transpile(m, cfg_ext)
  assert_true(out_ext.data_bin is Some(_))
  assert_eq(out_ext.stats.total_data_bytes, 16)

  let cfg_inl : @wasm2moon.TranspileConfig = {
    mod_name: "test/inldata",
    chunk_size: 16,
    external_data_threshold: 64,
    enable_dce: true,
    override_funcs: [],
    drop_overridden_bodies: false,
  }
  let out_inl = @wasm2moon.transpile(m, cfg_inl)
  assert_true(out_inl.data_bin is None)
}

///|
test "override_funcs routes intra-chunk calls via fn_sig and emits Overrides" {
  // type 0: (i32) -> (i32)
  // func 0 (helper, exported "helper"): returns x + 1
  // func 1 (entry, exported "entry"): calls func 0(x) + 10
  let type_sec = [1, 0x60, 1, 0x7F, 1, 0x7F]
  let func_sec = [2, 0, 0]
  let export_sec = [
    2, 6, 0x68, 0x65, 0x6C, 0x70, 0x65, 0x72, 0x00, 0, // "helper" -> 0
     5, 0x65, 0x6E, 0x74, 0x72, 0x79, 0x00, 1, // "entry" -> 1
  ]
  let f0 = [0, 0x20, 0, 0x41, 1, 0x6A, 0x0B]
  let f1 = [0, 0x20, 0, 0x10, 0, 0x41, 10, 0x6A, 0x0B]
  let code_sec : Array[Int32] = [2]
  for body in [f0, f1] {
    code_sec.push(body.length())
    for b in body {
      code_sec.push(b)
    }
  }
  let wasm = make_wasm([
    (1, type_sec),
    (3, func_sec),
    (7, export_sec),
    (10, code_sec),
  ])
  let m = @wasm2moon.decode(wasm)

  // Keep original body
  let cfg_keep : @wasm2moon.TranspileConfig = {
    ..@wasm2moon.TranspileConfig::default("test/ov_keep"),
    override_funcs: ["helper"],
    drop_overridden_bodies: false,
  }
  let out_keep = @wasm2moon.transpile(m, cfg_keep)
  assert_eq(out_keep.stats.num_overridden_funcs, 1)
  assert_eq(out_keep.stats.num_defined_funcs, 2)
  let rt_mbt = find_file(out_keep.files, "rt/runtime.mbt").unwrap()
  assert_true(rt_mbt.contains("pub(all) struct Overrides"))
  assert_true(rt_mbt.contains("helper : ((Runtime, Int) -> Int)?"))
  let funcs = find_file(out_keep.files, "chunk_000/funcs.mbt").unwrap()
  // Even though func 0 and func 1 are in the same chunk, call to helper must go via rt.fn_sig_0[0]
  assert_true(funcs.contains("(rt.fn_sig_0[0])(rt, l_0)"))
  let reg = find_file(out_keep.files, "boot/register.mbt").unwrap()
  assert_true(reg.contains("fn apply_overrides("))
  assert_true(reg.contains("match overrides.helper"))

  // Drop overridden body
  let cfg_drop : @wasm2moon.TranspileConfig = {
    ..@wasm2moon.TranspileConfig::default("test/ov_drop"),
    override_funcs: ["helper"],
    drop_overridden_bodies: true,
  }
  let out_drop = @wasm2moon.transpile(m, cfg_drop)
  assert_eq(out_drop.stats.num_overridden_funcs, 1)
  assert_eq(out_drop.stats.num_defined_funcs, 1)
  let reg_drop = find_file(out_drop.files, "boot/register.mbt").unwrap()
  assert_true(reg_drop.contains("unimplemented override: helper"))
}

///|
test "snapshot and restore APIs are emitted in rt and boot" {
  // Module with 1 i32 global, 1 i64 global, 1 memory, 1 func
  let type_sec = [1, 0x60, 0, 1, 0x7F]
  let func_sec = [1, 0]
  let mem_sec = [1, 0x00, 1]
  let global_sec = [
    2, 0x7F, 1, 0x41, 7, 0x0B, // mut i32 = 7
     0x7E, 1, 0x42, 42, 0x0B, // mut i64 = 42
  ]
  let export_sec = [1, 3, 0x67, 0x65, 0x74, 0x00, 0]
  let f0 = [0, 0x23, 0, 0x0B]
  let code_sec : Array[Int32] = [1, f0.length()]
  for b in f0 {
    code_sec.push(b)
  }
  let wasm = make_wasm([
    (1, type_sec),
    (3, func_sec),
    (5, mem_sec),
    (6, global_sec),
    (7, export_sec),
    (10, code_sec),
  ])
  let m = @wasm2moon.decode(wasm)
  let out = @wasm2moon.transpile(
    m,
    @wasm2moon.TranspileConfig::default("test/snap"),
  )
  let rt_mbt = find_file(out.files, "rt/runtime.mbt").unwrap()
  assert_true(rt_mbt.contains("pub(all) struct Snapshot"))
  assert_true(rt_mbt.contains("pub fn Runtime::snapshot("))
  assert_true(rt_mbt.contains("pub fn Runtime::restore("))
  assert_true(rt_mbt.contains("pub fn Snapshot::to_bytes("))
  assert_true(rt_mbt.contains("pub fn Snapshot::from_bytes("))
  assert_true(rt_mbt.contains("snap_push_i64"))
  let boot_mod = find_file(out.files, "boot/module.mbt").unwrap()
  assert_true(boot_mod.contains("pub fn Module::snapshot("))
  assert_true(boot_mod.contains("pub fn Module::restore("))
}

///|
test "spec compliance: keyword escaping, mem_addr, table_maxs, drop eval, f32_convert_i64_s" {
  // type 0: (i32, i32) -> (i32), type 1: (i64) -> (f32)
  let type_sec = [2, 0x60, 2, 0x7F, 0x7F, 1, 0x7F, 0x60, 1, 0x7E, 1, 0x7D]
  let func_sec = [2, 0, 1]
  // 1 funcref table with min=1, max=4
  let table_sec = [1, 0x70, 0x01, 1, 4]
  let mem_sec = [1, 0x00, 1]
  // exports: "and" -> func 0, "_" -> func 1
  let export_sec = [
    2, 3, 0x61, 0x6E, 0x64, 0x00, 0, // "and"
     1, 0x5F, 0x00, 1, // "_"
  ]
  // func 0: drop (i32.div_s p0 p1); i32.load offset=4 (p0)
  let f0 = [0, 0x20, 0, 0x20, 1, 0x6D, 0x1A, 0x20, 0, 0x28, 2, 4, 0x0B]
  // func 1: f32.convert_i64_s(p0)
  let f1 = [0, 0x20, 0, 0xB4, 0x0B]
  let code_sec : Array[Int32] = [2]
  for body in [f0, f1] {
    code_sec.push(body.length())
    for b in body {
      code_sec.push(b)
    }
  }
  let wasm = make_wasm([
    (1, type_sec),
    (3, func_sec),
    (4, table_sec),
    (5, mem_sec),
    (7, export_sec),
    (10, code_sec),
  ])
  let m = @wasm2moon.decode(wasm)
  let out = @wasm2moon.transpile(
    m,
    @wasm2moon.TranspileConfig::default("test/spec_fixes"),
  )
  let boot_mod = find_file(out.files, "boot/module.mbt").unwrap()
  assert_true(boot_mod.contains("pub fn Module::w_and("))
  assert_true(boot_mod.contains("pub fn Module::w__("))
  let funcs = find_file(out.files, "chunk_000/funcs.mbt").unwrap()
  assert_true(funcs.contains("ignore(@rt.i32_div_s("))
  assert_true(funcs.contains("@rt.mem_addr("))
  assert_true(funcs.contains("@rt.f32_convert_i64_s("))
  let rt_mbt = find_file(out.files, "rt/runtime.mbt").unwrap()
  assert_true(rt_mbt.contains("table_maxs : FixedArray[Int]"))
}
