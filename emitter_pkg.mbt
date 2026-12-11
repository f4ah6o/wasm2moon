///|
fn eval_const_i32(expr : Array[Instr]) -> Int32 {
  match expr {
    [I32Const(v)] => v
    _ => 0
  }
}

///|
fn eval_const_expr_mbt(expr : Array[Instr], vt : ValType) -> String {
  match expr {
    [I32Const(v)] => v.to_string()
    [I64Const(v)] => v.to_string() + "L"
    [F32Const(v)] => "Float::reinterpret_from_int(\{v.reinterpret_as_int()})"
    [F64Const(v)] => "(\{v.reinterpret_as_int64()}L).reinterpret_as_double()"
    [RefNull(_)] => "-1"
    [RefFunc(idx)] => idx.to_string()
    [GlobalGet(idx)] => "rt.g_\{idx}"
    _ => valtype_zero(vt)
  }
}

///|
fn chunk_pkg_name(chunk_id : Int32) -> String {
  let s = chunk_id.to_string()
  if chunk_id < 10 {
    "chunk_00" + s
  } else if chunk_id < 100 {
    "chunk_0" + s
  } else {
    "chunk_" + s
  }
}

///|
fn emit_bytes_literal(b : Bytes) -> String {
  let sb = StringBuilder(capacity=b.length() * 4 + 4)
  sb.write_string("b\"")
  for i = 0; i < b.length(); i = i + 1 {
    let v = b[i].to_int()
    let hi = (v >> 4) & 0xF
    let lo = v & 0xF
    let hex = "0123456789abcdef"
    sb.write_string("\\x")
    sb.write_char(hex[hi].to_int().unsafe_to_char())
    sb.write_char(hex[lo].to_int().unsafe_to_char())
  }
  sb.write_char('"')
  sb.to_string()
}

///|
fn emit_rt_runtime(m : WasmModule, plan : ModulePlan) -> String {
  let sb = StringBuilder(capacity=4096)

  // Host struct
  sb.write_string("///|\npub(all) struct Host {\n")
  let mut has_imports = false
  for fp in plan.funcs {
    match fp.import_field {
      Some(field) => {
        has_imports = true
        let ft = plan.canonical_sigs[fp.sig_id]
        let fty = fn_type_to_mbt(ft, "")
        sb.write_string("  \{field} : \{fty}\n")
      }
      None => ()
    }
  }
  if !has_imports {
    sb.write_string("  _unused : Int\n")
  }
  sb.write_string("}\n\n")

  // Host::stub
  sb.write_string("///|\npub fn Host::stub() -> Host {\n  {\n")
  if !has_imports {
    sb.write_string("    _unused: 0,\n")
  } else {
    for fp in plan.funcs {
      match fp.import_field {
        Some(field) => {
          let ft = plan.canonical_sigs[fp.sig_id]
          sb.write_string("    \{field}: fn(_rt")
          for i = 0; i < ft.params.length(); i = i + 1 {
            sb.write_string(", _p\{i}")
          }
          sb.write_string(") { abort(\"unimplemented import: \{field}\") },\n")
        }
        None => ()
      }
    }
  }
  sb.write_string("  }\n}\n\n")

  // Runtime struct
  sb.write_string("///|\npub(all) struct Runtime {\n")
  sb.write_string("  mem : Memory\n")
  sb.write_string("  host : Host\n")
  sb.write_string("  tables : FixedArray[FixedArray[Int]]\n")
  sb.write_string("  data_segs : FixedArray[Bytes]\n")
  sb.write_string("  elem_segs : FixedArray[FixedArray[Int]]\n")
  sb.write_string("  func_sig : FixedArray[Int]\n")
  sb.write_string("  func_slot : FixedArray[Int]\n")
  for i = 0; i < plan.global_types.length(); i = i + 1 {
    sb.write_string("  mut g_\{i} : \{valtype_to_mbt(plan.global_types[i])}\n")
  }
  for sid = 0; sid < plan.canonical_sigs.length(); sid = sid + 1 {
    let ft = plan.canonical_sigs[sid]
    let fty = fn_type_to_mbt(ft, "")
    sb.write_string("  fn_sig_\{sid} : FixedArray[\{fty}]\n")
  }
  sb.write_string("}\n\n")

  // Runtime::new
  let min_pages = if plan.has_memory { plan.mem_min } else { 0 }
  let max_pages = if plan.has_memory { plan.mem_max } else { 0 }
  let num_funcs = plan.funcs.length()
  sb.write_string("///|\npub fn Runtime::new(host : Host) -> Runtime {\n")
  sb.write_string("  let tables : FixedArray[FixedArray[Int]] = [\n")
  for tmin in plan.table_mins {
    sb.write_string("    FixedArray::make(\{tmin}, -1),\n")
  }
  sb.write_string("  ]\n")
  sb.write_string(
    "  let data_segs : FixedArray[Bytes] = FixedArray::make(\{m.datas.length()}, b\"\")\n",
  )
  sb.write_string(
    "  let elem_segs : FixedArray[FixedArray[Int]] = FixedArray::make(\{m.elems.length()}, [])\n",
  )
  sb.write_string("  {\n")
  sb.write_string("    mem: Memory::new(\{min_pages}, \{max_pages}),\n")
  sb.write_string("    host,\n")
  sb.write_string("    tables,\n")
  sb.write_string("    data_segs,\n")
  sb.write_string("    elem_segs,\n")
  sb.write_string("    func_sig: FixedArray::make(\{num_funcs}, -1),\n")
  sb.write_string("    func_slot: FixedArray::make(\{num_funcs}, 0),\n")
  for i = 0; i < plan.global_types.length(); i = i + 1 {
    sb.write_string("    g_\{i}: \{valtype_zero(plan.global_types[i])},\n")
  }
  for sid = 0; sid < plan.canonical_sigs.length(); sid = sid + 1 {
    let cnt = plan.sig_counts[sid]
    let ft = plan.canonical_sigs[sid]
    sb.write_string("    fn_sig_\{sid}: FixedArray::make(\{cnt}, fn(_rt")
    for p = 0; p < ft.params.length(); p = p + 1 {
      sb.write_string(", _p\{p}")
    }
    sb.write_string(") { abort(\"uninitialized func sig \{sid}\") }),\n")
  }
  sb.write_string("  }\n}\n\n")

  // Table & bulk memory/elem helpers
  sb.write_string(
    (
      #|///|
      #|pub fn Runtime::table_get(self : Runtime, tidx : Int, idx : Int) -> Int {
      #|  self.tables[tidx][idx]
      #|}
      #|
      #|///|
      #|pub fn Runtime::table_set(self : Runtime, tidx : Int, idx : Int, val : Int) -> Unit {
      #|  self.tables[tidx][idx] = val
      #|}
      #|
      #|///|
      #|pub fn Runtime::table_size(self : Runtime, tidx : Int) -> Int {
      #|  self.tables[tidx].length()
      #|}
      #|
      #|///|
      #|pub fn Runtime::table_grow(self : Runtime, tidx : Int, init_v : Int, delta : Int) -> Int {
      #|  let old = self.tables[tidx]
      #|  let old_len = old.length()
      #|  if delta < 0 { return -1 }
      #|  let next = FixedArray::make(old_len + delta, init_v)
      #|  for i = 0; i < old_len; i = i + 1 { next[i] = old[i] }
      #|  self.tables[tidx] = next
      #|  old_len
      #|}
      #|
      #|///|
      #|pub fn Runtime::table_fill(self : Runtime, tidx : Int, dst : Int, val : Int, n : Int) -> Unit {
      #|  let tbl = self.tables[tidx]
      #|  for i = 0; i < n; i = i + 1 { tbl[dst + i] = val }
      #|}
      #|
      #|///|
      #|pub fn Runtime::table_copy(self : Runtime, dst_t : Int, src_t : Int, dst : Int, src : Int, n : Int) -> Unit {
      #|  let dt = self.tables[dst_t]
      #|  let st = self.tables[src_t]
      #|  if dst <= src {
      #|    for i = 0; i < n; i = i + 1 { dt[dst + i] = st[src + i] }
      #|  } else {
      #|    for i = n - 1; i >= 0; i = i - 1 { dt[dst + i] = st[src + i] }
      #|  }
      #|}
      #|
      #|///|
      #|pub fn Runtime::table_init(self : Runtime, eidx : Int, tidx : Int, dst : Int, src : Int, n : Int) -> Unit {
      #|  let seg = self.elem_segs[eidx]
      #|  let tbl = self.tables[tidx]
      #|  for i = 0; i < n; i = i + 1 { tbl[dst + i] = seg[src + i] }
      #|}
      #|
      #|///|
      #|pub fn Runtime::elem_drop(self : Runtime, eidx : Int) -> Unit {
      #|  self.elem_segs[eidx] = []
      #|}
      #|
      #|///|
      #|pub fn Runtime::memory_init(self : Runtime, didx : Int, dst : Int, src : Int, n : Int) -> Unit {
      #|  self.mem.write_slice(dst, self.data_segs[didx], src, n)
      #|}
      #|
      #|///|
      #|pub fn Runtime::data_drop(self : Runtime, didx : Int) -> Unit {
      #|  self.data_segs[didx] = b""
      #|}
      #|
    ),
  )

  sb.to_string()
}

///|
fn emit_boot_files(
  m : WasmModule,
  plan : ModulePlan,
) -> (String, String, String, Bytes?) {
  // boot/moon.pkg
  let pkg_sb = StringBuilder(capacity=512)
  pkg_sb.write_string("import {\n")
  pkg_sb.write_string("  \"\{plan.mod_name}/rt\" @rt,\n")
  for c = 0; c < plan.num_chunks; c = c + 1 {
    let cname = chunk_pkg_name(c)
    pkg_sb.write_string("  \"\{plan.mod_name}/\{cname}\" @\{cname},\n")
  }
  pkg_sb.write_string("}\n")

  // Pack external data.bin if needed
  let data_offsets : Array[(Int32, Int32)] = Array(capacity=m.datas.length())
  let data_bin : Bytes? = if plan.use_external_data {
    let all = FixedArray::make(plan.total_data_bytes, b'\x00')
    let mut off = 0
    for d in m.datas {
      let n = d.data.length()
      data_offsets.push((off, n))
      for i = 0; i < n; i = i + 1 {
        all[off + i] = d.data[i]
      }
      off += n
    }
    Some(Bytes::from_array(all))
  } else {
    None
  }

  // boot/register.mbt (split into small top-level helper functions for fast compilation)
  let reg = StringBuilder(capacity=4096)
  let reg_batch = 500
  let num_batches = (plan.funcs.length() + reg_batch - 1) / reg_batch
  for b = 0; b < num_batches; b = b + 1 {
    reg.write_string(
      "///|\nfn register_funcs_\{b}(rt : @rt.Runtime) -> Unit {\n",
    )
    let start_f = b * reg_batch
    let end_f = if start_f + reg_batch < plan.funcs.length() {
      start_f + reg_batch
    } else {
      plan.funcs.length()
    }
    for fi = start_f; fi < end_f; fi = fi + 1 {
      let fp = plan.funcs[fi]
      if fp.chunk_id == -2 {
        continue
      }
      reg.write_string("  rt.func_sig[\{fp.wasm_idx}] = \{fp.sig_id}\n")
      reg.write_string("  rt.func_slot[\{fp.wasm_idx}] = \{fp.slot_in_sig}\n")
      match fp.import_field {
        Some(field) =>
          reg.write_string(
            "  rt.fn_sig_\{fp.sig_id}[\{fp.slot_in_sig}] = rt.host.\{field}\n",
          )
        None => {
          let cname = chunk_pkg_name(fp.chunk_id)
          reg.write_string(
            "  rt.fn_sig_\{fp.sig_id}[\{fp.slot_in_sig}] = @\{cname}.\{fp.mbt_name}\n",
          )
        }
      }
    }
    reg.write_string("}\n\n")
  }

  reg.write_string(
    "///|\nfn register_all(rt : @rt.Runtime, data_bin : Bytes) -> Unit {\n",
  )
  reg.write_string("  ignore(data_bin)\n")
  for b = 0; b < num_batches; b = b + 1 {
    reg.write_string("  register_funcs_\{b}(rt)\n")
  }

  // Initialize defined globals
  for i = 0; i < m.globals.length(); i = i + 1 {
    let g = m.globals[i]
    let gidx = plan.num_imported_globals + i
    let expr = eval_const_expr_mbt(g.init, g.val_type)
    reg.write_string("  rt.g_\{gidx} = \{expr}\n")
  }

  // Initialize element segments & active table entries
  for i = 0; i < m.elems.length(); i = i + 1 {
    let seg = m.elems[i]
    match seg.mode {
      Active(tidx, offset_expr) => {
        let off = eval_const_i32(offset_expr)
        for j = 0; j < seg.func_indices.length(); j = j + 1 {
          reg.write_string(
            "  rt.table_set(\{tidx}, \{off + j}, \{seg.func_indices[j]})\n",
          )
        }
      }
      Passive => {
        reg.write_string("  rt.elem_segs[\{i}] = [")
        for j = 0; j < seg.func_indices.length(); j = j + 1 {
          if j > 0 {
            reg.write_string(", ")
          }
          reg.write_string(seg.func_indices[j].to_string())
        }
        reg.write_string("]\n")
      }
      Declarative => ()
    }
  }

  // Initialize data segments
  for i = 0; i < m.datas.length(); i = i + 1 {
    let seg = m.datas[i]
    if plan.use_external_data {
      let (bin_off, bin_len) = data_offsets[i]
      match seg.mode {
        Active(_, offset_expr) => {
          let mem_off = eval_const_i32(offset_expr)
          reg.write_string(
            "  rt.mem.write_slice(\{mem_off}, data_bin, \{bin_off}, \{bin_len})\n",
          )
        }
        Passive => {
          reg.write_string("  {\n")
          reg.write_string(
            "    let buf = FixedArray::make(\{bin_len}, b'\\x00')\n",
          )
          reg.write_string(
            "    for k = 0; k < \{bin_len}; k = k + 1 { buf[k] = data_bin[\{bin_off} + k] }\n",
          )
          reg.write_string("    rt.data_segs[\{i}] = Bytes::from_array(buf)\n")
          reg.write_string("  }\n")
        }
      }
    } else {
      let lit = emit_bytes_literal(seg.data)
      match seg.mode {
        Active(_, offset_expr) => {
          let mem_off = eval_const_i32(offset_expr)
          reg.write_string("  rt.mem.write_bytes(\{mem_off}, \{lit})\n")
        }
        Passive => reg.write_string("  rt.data_segs[\{i}] = \{lit}\n")
      }
    }
  }

  // Start function
  match m.start {
    Some(fidx) => {
      let fp = plan.funcs[fidx]
      reg.write_string("  (rt.fn_sig_\{fp.sig_id}[\{fp.slot_in_sig}])(rt)\n")
    }
    None => ()
  }
  reg.write_string("}\n")

  // boot/module.mbt
  let mod_sb = StringBuilder(capacity=2048)
  mod_sb.write_string(
    (
      #|///|
      #|pub(all) struct Module {
      #|  rt : @rt.Runtime
      #|}
      #|
      #|///|
      #|pub fn Module::new(
      #|  host? : @rt.Host = @rt.Host::stub(),
      #|  data_bin? : Bytes = b"",
      #|) -> Module {
      #|  let rt = @rt.Runtime::new(host)
      #|  register_all(rt, data_bin)
      #|  { rt, }
      #|}
      #|
    ),
  )

  let used_export_names : Map[String, Int32] = Map([])
  used_export_names["new"] = 1
  for exp in m.exports {
    let base = sanitize_ident(exp.name)
    let mname = match used_export_names.get(base) {
      None => {
        used_export_names[base] = 1
        base
      }
      Some(c) => {
        used_export_names[base] = c + 1
        base + "_" + c.to_string()
      }
    }
    match exp.kind {
      Func => {
        let fp = plan.funcs[exp.index]
        let ft = plan.canonical_sigs[fp.sig_id]
        mod_sb.write_string("\n///|\npub fn Module::\{mname}(self : Module")
        for i = 0; i < ft.params.length(); i = i + 1 {
          mod_sb.write_string(", p_\{i} : \{valtype_to_mbt(ft.params[i])}")
        }
        mod_sb.write_string(") -> \{results_to_mbt(ft.results)} {\n")
        mod_sb.write_string(
          "  (self.rt.fn_sig_\{fp.sig_id}[\{fp.slot_in_sig}])(self.rt",
        )
        for i = 0; i < ft.params.length(); i = i + 1 {
          mod_sb.write_string(", p_\{i}")
        }
        mod_sb.write_string(")\n}\n")
      }
      Global => {
        let vt = plan.global_types[exp.index]
        mod_sb.write_string(
          "\n///|\npub fn Module::\{mname}(self : Module) -> \{valtype_to_mbt(vt)} {\n",
        )
        mod_sb.write_string("  self.rt.g_\{exp.index}\n}\n")
      }
      Memory => {
        mod_sb.write_string(
          "\n///|\npub fn Module::\{mname}(self : Module) -> @rt.Memory {\n",
        )
        mod_sb.write_string("  self.rt.mem\n}\n")
      }
      Table => ()
    }
  }

  (pkg_sb.to_string(), reg.to_string(), mod_sb.to_string(), data_bin)
}

///|
pub fn transpile(
  m : WasmModule,
  cfg : TranspileConfig,
) -> TranspileOutput raise TranspileError {
  let plan = build_module_plan(m, cfg)
  let files : Array[GeneratedFile] = []

  // Root moon.mod
  let moon_mod = "name = \"\{cfg.mod_name}\"\nversion = \"0.1.0\"\npreferred_target = \"native\"\n"
  files.push({ path: "moon.mod", content: moon_mod, })

  // rt/ package
  files.push({ path: "rt/moon.pkg", content: "\n", })
  files.push({ path: "rt/memory.mbt", content: emit_rt_memory(), })
  files.push({ path: "rt/ops.mbt", content: emit_rt_ops(), })
  files.push({ path: "rt/runtime.mbt", content: emit_rt_runtime(m, plan), })

  // chunk_NNN/ packages (only reachable functions!)
  let num_live = plan.reachable_def_indices.length()
  let chunk_pkg_content = "import {\n  \"\{cfg.mod_name}/rt\" @rt,\n}\n\nwarnings = \"-1-2-10-14-15-37\"\n"
  for c = 0; c < plan.num_chunks; c = c + 1 {
    let cname = chunk_pkg_name(c)
    files.push({ path: "\{cname}/moon.pkg", content: chunk_pkg_content, })
    let start_i = c * plan.chunk_size
    let end_i = if start_i + plan.chunk_size < num_live {
      start_i + plan.chunk_size
    } else {
      num_live
    }
    let sb = StringBuilder(capacity=4096)
    for k = start_i; k < end_i; k = k + 1 {
      let def_i = plan.reachable_def_indices[k]
      sb.write_string(emit_defined_function(m, plan, def_i))
    }
    files.push({ path: "\{cname}/funcs.mbt", content: sb.to_string(), })
  }

  // boot/ package
  let (boot_pkg, boot_reg, boot_mod, data_bin) = emit_boot_files(m, plan)
  files.push({ path: "boot/moon.pkg", content: boot_pkg, })
  files.push({ path: "boot/register.mbt", content: boot_reg, })
  files.push({ path: "boot/module.mbt", content: boot_mod, })

  {
    files,
    data_bin,
    stats: {
      num_imports: plan.num_imported_funcs,
      num_defined_funcs: num_live,
      num_dropped_funcs: plan.num_dropped_funcs,
      num_chunks: plan.num_chunks,
      num_canonical_sigs: plan.canonical_sigs.length(),
      total_data_bytes: plan.total_data_bytes,
    },
  }
}
