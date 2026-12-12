///|
pub struct QuickJS {
  m : @boot.Module
  logs : Array[String]
}

///|
fn read_utf8(mem : @rt.Memory, ptr : Int, len : Int) -> String {
  let bytes = Bytes::makei(len, fn(i) { mem.data[ptr + i] })
  @utf8.decode_lossy(bytes[:])
}

///|
pub fn QuickJS::new() -> QuickJS {
  let logs : Array[String] = []
  let mut clock_ns : Int64 = 1_700_000_000_000_000_000L
  let host : @rt.Host = {
    env_js_atomics_free_waiters: fn(_rt, _p0) { () },
    env_host_log: fn(rt, ptr, len) { logs.push(read_utf8(rt.mem, ptr, len)) },
    wasi_snapshot_preview1_clock_time_get: fn(rt, _id, _prec, out_ptr) {
      clock_ns = clock_ns + 1_000_000L
      rt.mem.store_i64(out_ptr, clock_ns)
      0
    },
    wasi_snapshot_preview1_fd_close: fn(_rt, _fd) { 0 },
    wasi_snapshot_preview1_fd_seek: fn(_rt, _fd, _off, _whence, _out) { 0 },
    wasi_snapshot_preview1_fd_write: fn(rt, _fd, iovs, iovs_len, nwritten) {
      let mut total = 0
      for i = 0; i < iovs_len; i = i + 1 {
        let len = rt.mem.load_i32(iovs + i * 8 + 4)
        total = total + len
      }
      rt.mem.store_i32(nwritten, total)
      0
    },
  }
  let m = @boot.Module::new(host~)
  m._initialize()
  ignore(m.qjs_init())
  { m, logs }
}

///|
pub fn QuickJS::eval(self : QuickJS, code : String) -> Result[String, String] {
  let code_bytes = @utf8.encode(code)
  let code_len = code_bytes.length()
  let code_ptr = self.m.qjs_alloc(code_len + 1)
  if code_ptr == 0 {
    return Err("qjs_alloc failed")
  }
  let mem = self.m.memory()
  for i = 0; i < code_len; i = i + 1 {
    mem.data[code_ptr + i] = code_bytes[i]
  }
  mem.data[code_ptr + code_len] = b'\x00'
  let out_buf = self.m.qjs_alloc(8)
  if out_buf == 0 {
    self.m.qjs_free(code_ptr)
    return Err("qjs_alloc failed for out_buf")
  }
  let rc = self.m.qjs_eval(code_ptr, code_len, out_buf, out_buf + 4)
  // Re-fetch mem in case memory.grow occurred during JS evaluation
  let mem2 = self.m.memory()
  let res_ptr = mem2.load_i32(out_buf)
  let res_len = mem2.load_i32(out_buf + 4)
  let text = if res_ptr != 0 && res_len > 0 {
    read_utf8(mem2, res_ptr, res_len)
  } else {
    ""
  }
  if res_ptr != 0 {
    self.m.qjs_free(res_ptr)
  }
  self.m.qjs_free(out_buf)
  self.m.qjs_free(code_ptr)
  if rc == 0 {
    Ok(text)
  } else {
    Err(text)
  }
}

///|
pub fn QuickJS::take_logs(self : QuickJS) -> Array[String] {
  let out = self.logs.copy()
  self.logs.clear()
  out
}

///|
pub fn QuickJS::snapshot(self : QuickJS) -> Bytes {
  self.m.snapshot().to_bytes()
}

///|
pub fn QuickJS::restore(self : QuickJS, snap_bytes : Bytes) -> Bool {
  match @rt.Snapshot::from_bytes(snap_bytes) {
    Some(snap) => {
      self.m.restore(snap)
      true
    }
    None => false
  }
}
