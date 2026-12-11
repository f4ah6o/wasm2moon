///|
/// Helper to build a valid minimal Wasm binary from raw section bytes.
fn make_wasm(sections : Array[(Int, Array[Int])]) -> Bytes {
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
test "decode and transpile fib + memory + br_table + call_indirect + host import" {
  // Build a real Wasm module with:
  // - Type 0: (i32) -> (i32)
  // - Type 1: (i32, i32) -> (i32)
  // - Import 0: env.host_add : type 1
  // - Func 1 (def 0): fib(n: i32) -> i32 using loop + br_if
  // - Func 2 (def 1): mem_sum(base, len) -> i32 using memory load/store + call host_add
  // - Func 3 (def 2): dispatch(idx, x) -> i32 using br_table + call_indirect
  // - Table 0: funcref min 2, Elem: [1, 1]
  // - Memory 0: min 1, Data: at offset 0, [10, 0, 0, 0, 20, 0, 0, 0, 12, 0, 0, 0]
  // - Export: "fib" -> 1, "mem_sum" -> 2, "dispatch" -> 3, "memory" -> 0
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
    4,
    3, 0x66, 0x69, 0x62, 0x00, 1, // "fib" -> func 1
    7, 0x6D, 0x65, 0x6D, 0x5F, 0x73, 0x75, 0x6D, 0x00, 2, // "mem_sum" -> func 2
    8, 0x64, 0x69, 0x73, 0x70, 0x61, 0x74, 0x63, 0x68, 0x00, 3, // "dispatch" -> func 3
    6, 0x6D, 0x65, 0x6D, 0x6F, 0x72, 0x79, 0x02, 0, // "memory" -> mem 0
  ]
  let elem_sec = [
    1,
    0, 0x41, 0, 0x0B, // active table 0 offset 0
    2, 1, 1, // [func 1, func 1]
  ]

  // Func 1: iterative fib(n) -> i32
  // locals: 3 x i32 (l1=a=0, l2=b=1, l3=tmp)
  let fib_body = [
    1, 3, 0x7F, // 1 decl: 3 x i32
    0x41, 0, 0x21, 1, // l1 = 0
    0x41, 1, 0x21, 2, // l2 = 1
    0x02, 0x40, // block
      0x03, 0x40, // loop
        0x20, 0, 0x45, 0x0D, 1, // if l0 == 0 br 1 (break block)
        0x20, 1, 0x20, 2, 0x6A, 0x21, 3, // l3 = l1 + l2
        0x20, 2, 0x21, 1, // l1 = l2
        0x20, 3, 0x21, 2, // l2 = l3
        0x20, 0, 0x41, 1, 0x6B, 0x21, 0, // l0 = l0 - 1
        0x0C, 0, // br 0 (continue loop)
      0x0B,
    0x0B,
    0x20, 1, // return l1
    0x0B,
  ]

  // Func 2: mem_sum(base, count) -> sum of count i32s via host_add(acc, mem[base + i*4])
  // locals: 2 x i32 (l2=acc, l3=i)
  let mem_sum_body = [
    1, 2, 0x7F,
    0x02, 0x40,
      0x03, 0x40,
        0x20, 3, 0x20, 1, 0x4E, 0x0D, 1, // if l3 >= l1 break
        0x20, 2, // acc
        0x20, 0, 0x20, 3, 0x41, 2, 0x74, 0x6A, // base + (i << 2)
        0x28, 2, 0, // i32.load align=2 offset=0
        0x10, 0, // call host_add (func 0)
        0x21, 2, // acc = ...
        0x20, 3, 0x41, 1, 0x6A, 0x21, 3, // i += 1
        0x0C, 0,
      0x0B,
    0x0B,
    0x20, 2,
    0x0B,
  ]

  // Func 3: dispatch(mode, x) -> i32
  // br_table on mode: 0 => fib(x) via call_indirect, 1 => x * 2, default => x + 100
  let dispatch_body = [
    0, // 0 locals
    0x02, 0x40, // outer (default)
      0x02, 0x40, // case 1
        0x02, 0x40, // case 0
          0x20, 0, // mode
          0x0E, 2, 0, 1, 2, // br_table [0, 1] default 2
        0x0B,
        // case 0: call_indirect type 0 table 0 (x, idx=0)
        0x20, 1, 0x41, 0, 0x11, 0, 0, 0x0F,
      0x0B,
      // case 1: x * 2
      0x20, 1, 0x41, 2, 0x6C, 0x0F,
    0x0B,
    // default: x + 100
    0x20, 1, 0x41, 0xE4, 0x00, 0x6A, // i32.const 100 (sleb128: 0xE4 0x00)
    0x0B,
  ]

  let code_sec : Array[Int] = [3]
  for body in [fib_body, mem_sum_body, dispatch_body] {
    code_sec.push(body.length())
    for b in body {
      code_sec.push(b)
    }
  }

  let data_sec = [
    1,
    0, 0x41, 0, 0x0B, // active mem 0 offset 0
    12, 10, 0, 0, 0, 20, 0, 0, 0, 12, 0, 0, 0,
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

  let m = decode(wasm)
  assert_eq(m.types.length(), 2)
  assert_eq(m.codes.length(), 3)
  assert_eq(m.exports.length(), 4)

  // Force cross-chunk calls by setting chunk_size = 1
  let cfg : TranspileConfig = {
    mod_name: "test/demo",
    chunk_size: 1,
    external_data_threshold: 65536,
    enable_dce: true,
  }
  let out = transpile(m, cfg)
  assert_eq(out.stats.num_chunks, 3)
  assert_eq(out.stats.num_defined_funcs, 3)
  assert_eq(out.stats.num_imports, 1)
}

///|
test "dce drops unreachable defined functions" {
  // Type 0: () -> (i32)
  // Func 0 (exported): returns 42
  // Func 1 (unreachable dead func): returns 99
  let type_sec = [1, 0x60, 0, 1, 0x7F]
  let func_sec = [2, 0, 0]
  let export_sec = [1, 4, 0x6D, 0x61, 0x69, 0x6E, 0x00, 0]
  let f0 = [0, 0x41, 42, 0x0B]
  let f1 = [0, 0x41, 0xE3, 0x00, 0x0B]
  let code_sec : Array[Int] = [2]
  for body in [f0, f1] {
    code_sec.push(body.length())
    for b in body {
      code_sec.push(b)
    }
  }
  let wasm = make_wasm([(1, type_sec), (3, func_sec), (7, export_sec), (10, code_sec)])
  let m = @wasm2moon.decode(wasm)
  let out = @wasm2moon.transpile(m, @wasm2moon.TranspileConfig::default("test/dce"))
  assert_eq(out.stats.num_defined_funcs, 1)
  assert_eq(out.stats.num_dropped_funcs, 1)
}
