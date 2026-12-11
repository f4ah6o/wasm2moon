///|
#borrow(path)
extern "C" fn w2m_read_file(path : Bytes) -> Bytes = "w2m_read_file"

///|
#borrow(path, data)
extern "C" fn w2m_write_file(path : Bytes, data : Bytes) -> Int32 = "w2m_write_file"

///|
fn str_to_utf8(s : String) -> Bytes {
  let out : Array[Byte] = Array(capacity=s.length())
  for ch in s {
    let cp = ch.to_int()
    if cp < 0x80 {
      out.push(cp.to_byte())
    } else if cp < 0x800 {
      out.push((0xC0 | (cp >> 6)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    } else if cp < 0x10000 {
      out.push((0xE0 | (cp >> 12)).to_byte())
      out.push((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    } else {
      out.push((0xF0 | (cp >> 18)).to_byte())
      out.push((0x80 | ((cp >> 12) & 0x3F)).to_byte())
      out.push((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    }
  }
  Bytes::from_array(out)
}

///|
fn parse_int_or(s : String, fallback : Int32) -> Int32 {
  let mut acc = 0
  let mut ok = false
  for ch in s {
    if ch >= '0' && ch <= '9' {
      acc = acc * 10 + (ch.to_int() - '0'.to_int())
      ok = true
    } else {
      return fallback
    }
  }
  if ok {
    acc
  } else {
    fallback
  }
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("Usage: wasm2moon <input.wasm> <out_dir> [mod_name] [chunk_size]")
    return
  }
  let in_path = args[1]
  let out_dir = args[2]
  let mod_name = if args.length() >= 4 { args[3] } else { "wasm2moon/gen" }
  let chunk_size = if args.length() >= 5 {
    parse_int_or(args[4], 250)
  } else {
    250
  }

  let raw = w2m_read_file(str_to_utf8(in_path))
  if raw.length() == 0 {
    println("error: failed to read \{in_path}")
    return
  }
  println("Read \{in_path} (\{raw.length()} bytes)")

  try {
    let m = @w2m.decode(raw)
    println("Decoded: \{@w2m.summarize(m)}")
    let cfg : @w2m.TranspileConfig = {
      mod_name,
      chunk_size,
      external_data_threshold: 65536,
      enable_dce: true,
    }
    let out = @w2m.transpile(m, cfg)
    for f in out.files {
      let full = out_dir + "/" + f.path
      let rc = w2m_write_file(str_to_utf8(full), str_to_utf8(f.content))
      if rc != 0 {
        println("error: failed to write \{full} (rc=\{rc})")
        return
      }
    }
    match out.data_bin {
      Some(db) => {
        let full = out_dir + "/data.bin"
        let rc = w2m_write_file(str_to_utf8(full), db)
        if rc != 0 {
          println("error: failed to write \{full} (rc=\{rc})")
          return
        }
        println("Wrote data.bin (\{db.length()} bytes)")
      }
      None => ()
    }
    println(
      "Generated \{out.files.length()} files in \{out_dir} (chunks=\{out.stats.num_chunks}, live_funcs=\{out.stats.num_defined_funcs}, dropped_funcs=\{out.stats.num_dropped_funcs}, sigs=\{out.stats.num_canonical_sigs})",
    )
  } catch {
    e => println("error: \{e}")
  }
}
