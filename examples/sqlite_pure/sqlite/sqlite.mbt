///|
#derive(Eq, Debug)
pub(all) enum Value {
  Null
  Int(Int64)
  Float(Double)
  Text(String)
  Blob(Bytes)
}

///|
#derive(Eq, Debug)
pub(all) struct QueryResult {
  columns : Array[String]
  rows : Array[Array[Value]]
}

///|
pub struct Sqlite {
  m : @boot.Module
}

///|
pub struct Database {
  m : @boot.Module
  handle : Int32
  mut closed : Bool
}

///|
pub struct Statement {
  m : @boot.Module
  db_handle : Int32
  handle : Int32
  mut finalized : Bool
}

///|
const SQLITE_OK : Int32 = 0

///|
const SQLITE_ROW : Int32 = 100

///|
const SQLITE_DONE : Int32 = 101

///|
const SQLITE_INTEGER : Int32 = 1

///|
const SQLITE_FLOAT : Int32 = 2

///|
const SQLITE_TEXT : Int32 = 3

///|
const SQLITE_BLOB : Int32 = 4

///|
const SQLITE_OPEN_READWRITE : Int32 = 2

///|
const SQLITE_OPEN_CREATE : Int32 = 4

///|
const SQLITE_TRANSIENT : Int32 = -1

///|
const SQLITE_DESERIALIZE_FREEONCLOSE : Int32 = 1

///|
const SQLITE_DESERIALIZE_RESIZEABLE : Int32 = 2

///|
const SQLITE_DESERIALIZE_READONLY : Int32 = 4

///|
fn build_host() -> @rt.Host {
  let mut clock_ns : Int64 = 1_765_500_000_000_000_000L
  let mut perf_ms : Double = 1.0
  {
    env___syscall_faccessat: fn(_rt, _dirfd, _path, _amode, _flags) { -2 }, // -ENOENT
    wasi_snapshot_preview1_fd_close: fn(_rt, _fd) { 0 },
    env_emscripten_date_now: fn(_rt) {
      clock_ns = clock_ns + 1_000_000L
      (clock_ns / 1_000_000L).to_double()
    },
    env___syscall_fchmod: fn(_rt, _fd, _mode) { -38 },
    env___syscall_chmod: fn(_rt, _path, _mode) { -38 },
    env___syscall_fchown32: fn(_rt, _fd, _owner, _group) { -38 },
    env___syscall_fcntl64: fn(_rt, _fd, _cmd, _varargs) { -38 },
    env___syscall_openat: fn(_rt, _dirfd, _path, _flags, _varargs) { -2 }, // -ENOENT
    env___syscall_ioctl: fn(_rt, _fd, _op, _varargs) { -38 },
    wasi_snapshot_preview1_fd_write: fn(rt, _fd, iovs, iovs_len, nwritten) {
      let mut total = 0
      for i = 0; i < iovs_len; i = i + 1 {
        let len = rt.mem.load_i32(iovs + i * 8 + 4)
        total = total + len
      }
      rt.mem.store_i32(nwritten, total)
      0
    },
    wasi_snapshot_preview1_fd_read: fn(rt, _fd, _iovs, _iovs_len, nread) {
      rt.mem.store_i32(nread, 0)
      0
    },
    env___syscall_fstat64: fn(_rt, _fd, _buf) { -38 },
    env___syscall_stat64: fn(_rt, _path, _buf) { -2 },
    env___syscall_newfstatat: fn(_rt, _dirfd, _path, _buf, _flags) { -2 },
    env___syscall_lstat64: fn(_rt, _path, _buf) { -2 },
    wasi_snapshot_preview1_fd_sync: fn(_rt, _fd) { 0 },
    env___syscall_ftruncate64: fn(_rt, _fd, _length) { -38 },
    env___syscall_getcwd: fn(rt, buf, size) {
      if size < 2 {
        return -34 // -ERANGE
      }
      rt.mem.store_8(buf, 47) // '/'
      rt.mem.store_8(buf + 1, 0)
      2
    },
    wasi_snapshot_preview1_environ_sizes_get: fn(rt, count_ptr, buf_size_ptr) {
      rt.mem.store_i32(count_ptr, 0)
      rt.mem.store_i32(buf_size_ptr, 0)
      0
    },
    wasi_snapshot_preview1_environ_get: fn(_rt, _environ, _environ_buf) { 0 },
    env___syscall_geteuid32: fn(_rt) { 0 },
    wasi_snapshot_preview1_fd_seek: fn(_rt, _fd, _offset, _whence, _new_off) {
      8 // EBADF
    },
    env___syscall_mkdirat: fn(_rt, _dirfd, _path, _mode) { -38 },
    env_emscripten_get_now: fn(_rt) {
      perf_ms = perf_ms + 0.1
      perf_ms
    },
    env__tzset_js: fn(rt, timezone, daylight, std_name, dst_name) {
      rt.mem.store_i32(timezone, 0)
      rt.mem.store_i32(daylight, 0)
      // "UTC\0"
      rt.mem.store_8(std_name, 85)
      rt.mem.store_8(std_name + 1, 84)
      rt.mem.store_8(std_name + 2, 67)
      rt.mem.store_8(std_name + 3, 0)
      rt.mem.store_8(dst_name, 85)
      rt.mem.store_8(dst_name + 1, 84)
      rt.mem.store_8(dst_name + 2, 67)
      rt.mem.store_8(dst_name + 3, 0)
    },
    env__localtime_js: fn(rt, time_sec, tm_ptr) {
      // Minimal UTC breakdown into struct tm (9 x i32 + tm_gmtoff + tm_zone)
      let secs_per_day : Int64 = 86400L
      let mut days = time_sec / secs_per_day
      let mut rem = time_sec % secs_per_day
      if rem < 0L {
        rem = rem + secs_per_day
        days = days - 1L
      }
      let sec = (rem % 60L).to_int()
      let min = (rem / 60L % 60L).to_int()
      let hour = (rem / 3600L).to_int()
      let mut wday = ((days + 4L) % 7L).to_int()
      if wday < 0 {
        wday = wday + 7
      }
      // Civil from days (Howard Hinnant algorithm)
      let z = days + 719468L
      let era = (if z >= 0L { z } else { z - 146096L }) / 146097L
      let doe = (z - era * 146097L).to_int()
      let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
      let mut y = yoe + (era * 400L).to_int()
      let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
      let mp = (5 * doy + 2) / 153
      let mday = doy - (153 * mp + 2) / 5 + 1
      let mon = if mp < 10 { mp + 2 } else { mp - 10 } // 0..11
      if mon <= 1 {
        y = y + 1
      }
      rt.mem.store_i32(tm_ptr + 0, sec)
      rt.mem.store_i32(tm_ptr + 4, min)
      rt.mem.store_i32(tm_ptr + 8, hour)
      rt.mem.store_i32(tm_ptr + 12, mday)
      rt.mem.store_i32(tm_ptr + 16, mon)
      rt.mem.store_i32(tm_ptr + 20, y - 1900)
      rt.mem.store_i32(tm_ptr + 24, wday)
      rt.mem.store_i32(tm_ptr + 28, doy)
      rt.mem.store_i32(tm_ptr + 32, 0) // tm_isdst
      rt.mem.store_i32(tm_ptr + 36, 0) // tm_gmtoff
      rt.mem.store_i32(tm_ptr + 40, 0) // tm_zone
      tm_ptr
    },
    env__munmap_js: fn(_rt, _addr, _len, _prot, _flags, _fd, _off) { -38 },
    env__mmap_js: fn(_rt, _len, _prot, _flags, _fd, _off, _allocated, _addr) {
      -38
    },
    wasi_snapshot_preview1_clock_time_get: fn(rt, _id, _prec, out_ptr) {
      clock_ns = clock_ns + 1_000_000L
      rt.mem.store_i64(out_ptr, clock_ns)
      0
    },
    env___syscall_readlinkat: fn(_rt, _dirfd, _path, _buf, _bufsize) { -2 },
    env___syscall_rmdir: fn(_rt, _path) { -38 },
    env_emscripten_get_heap_max: fn(_rt) { 0x7FFF0000 },
    env___syscall_unlinkat: fn(_rt, _dirfd, _path, _flags) { -38 },
    env___syscall_utimensat: fn(_rt, _dirfd, _path, _times, _flags) { -38 },
    wasi_snapshot_preview1_fd_fdstat_get: fn(_rt, _fd, _buf) { 8 }, // EBADF
    env_emscripten_resize_heap: fn(rt, requested_size) {
      let cur_pages = rt.mem.size()
      let req_pages = (requested_size + 65535) / 65536
      if req_pages <= cur_pages {
        return 1
      }
      let grown = if req_pages < cur_pages + cur_pages / 4 {
        cur_pages + cur_pages / 4
      } else {
        req_pages
      }
      let delta = grown - cur_pages
      if rt.mem.grow(delta) < 0 {
        if rt.mem.grow(req_pages - cur_pages) < 0 {
          return 0
        }
      }
      1
    },
  }
}

///|
fn alloc_cstr(m : @boot.Module, s : String) -> (Int32, Int32) {
  let bytes = @utf8.encode(s[:])
  let len = bytes.length()
  let ptr = m.sqlite3_malloc(len + 1)
  let mem = m.rt.mem.data
  for i = 0; i < len; i = i + 1 {
    mem[ptr + i] = bytes[i]
  }
  mem[ptr + len] = b'\x00'
  (ptr, len)
}

///|
fn alloc_bytes(m : @boot.Module, data : Bytes) -> Int32 {
  let len = data.length()
  let alloc_len = if len == 0 { 1 } else { len }
  let ptr = m.sqlite3_malloc64(alloc_len.to_int64())
  if ptr == 0 {
    return 0
  }
  let mem = m.rt.mem.data
  for i = 0; i < len; i = i + 1 {
    mem[ptr + i] = data[i]
  }
  ptr
}

///|
fn read_cstr(mem : @rt.Memory, ptr : Int32) -> String {
  if ptr == 0 {
    return ""
  }
  let data = mem.data
  let mut len = 0
  while data[ptr + len] != b'\x00' {
    len = len + 1
  }
  let bytes = Bytes::makei(len, fn(i) { data[ptr + i] })
  @utf8.decode_lossy(bytes[:])
}

///|
fn read_bytes(mem : @rt.Memory, ptr : Int32, len : Int32) -> Bytes {
  if ptr == 0 || len <= 0 {
    return b""
  }
  let data = mem.data
  Bytes::makei(len, fn(i) { data[ptr + i] })
}

///|
pub fn Sqlite::new() -> Result[Sqlite, String] {
  let m = @boot.Module::new(host=build_host())
  m.__wasm_call_ctors()
  let rc = m.sqlite3_initialize()
  if rc != SQLITE_OK {
    return Err("sqlite3_initialize failed: rc=\{rc}")
  }
  Ok({ m, })
}

///|
pub fn Sqlite::version(self : Sqlite) -> String {
  let ptr = self.m.sqlite3_libversion()
  read_cstr(self.m.rt.mem, ptr)
}

///|
pub fn Sqlite::snapshot(self : Sqlite) -> @rt.Snapshot {
  self.m.snapshot()
}

///|
pub fn Sqlite::restore(self : Sqlite, snap : @rt.Snapshot) -> Unit {
  self.m.restore(snap)
}

///|
pub fn Sqlite::open(
  self : Sqlite,
  path~ : String = ":memory:",
) -> Result[Database, String] {
  let (path_ptr, _) = alloc_cstr(self.m, path)
  let db_out_ptr = self.m.sqlite3_malloc(4)
  self.m.rt.mem.store_i32(db_out_ptr, 0)
  let rc = self.m.sqlite3_open_v2(
    path_ptr,
    db_out_ptr,
    SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE,
    0,
  )
  let handle = self.m.rt.mem.load_i32(db_out_ptr)
  self.m.sqlite3_free(path_ptr)
  self.m.sqlite3_free(db_out_ptr)
  if rc != SQLITE_OK {
    let msg = if handle != 0 {
      let s = read_cstr(self.m.rt.mem, self.m.sqlite3_errmsg(handle))
      let _ = self.m.sqlite3_close_v2(handle)
      s
    } else {
      "sqlite3_open_v2 failed: rc=\{rc}"
    }
    return Err(msg)
  }
  Ok({ m: self.m, handle, closed: false, })
}

///|
pub fn Sqlite::open_bytes(
  self : Sqlite,
  data : Bytes,
  read_only~ : Bool = false,
) -> Result[Database, String] {
  match self.open() {
    Err(e) => Err(e)
    Ok(db) =>
      match db.deserialize(data, read_only~) {
        Ok(_) => Ok(db)
        Err(e) => {
          db.close()
          Err(e)
        }
      }
  }
}

///|
pub fn Database::close(self : Database) -> Unit {
  if !self.closed {
    let _ = self.m.sqlite3_close_v2(self.handle)
    self.closed = true
  }
}

///|
pub fn Database::changes(self : Database) -> Int32 {
  self.m.sqlite3_changes(self.handle)
}

///|
pub fn Database::last_insert_rowid(self : Database) -> Int64 {
  self.m.sqlite3_last_insert_rowid(self.handle)
}

///|
pub fn Database::exec(self : Database, sql : String) -> Result[Unit, String] {
  if self.closed {
    return Err("database is closed")
  }
  let (sql_ptr, _) = alloc_cstr(self.m, sql)
  let errmsg_out = self.m.sqlite3_malloc(4)
  self.m.rt.mem.store_i32(errmsg_out, 0)
  let rc = self.m.sqlite3_exec(self.handle, sql_ptr, 0, 0, errmsg_out)
  let err_ptr = self.m.rt.mem.load_i32(errmsg_out)
  self.m.sqlite3_free(sql_ptr)
  self.m.sqlite3_free(errmsg_out)
  if rc != SQLITE_OK {
    let msg = if err_ptr != 0 {
      let s = read_cstr(self.m.rt.mem, err_ptr)
      self.m.sqlite3_free(err_ptr)
      s
    } else {
      read_cstr(self.m.rt.mem, self.m.sqlite3_errmsg(self.handle))
    }
    return Err("sqlite3_exec failed (rc=\{rc}): \{msg}")
  }
  Ok(())
}

///|
pub fn Database::prepare(
  self : Database,
  sql : String,
) -> Result[Statement, String] {
  if self.closed {
    return Err("database is closed")
  }
  let (sql_ptr, sql_len) = alloc_cstr(self.m, sql)
  let stmt_out = self.m.sqlite3_malloc(4)
  self.m.rt.mem.store_i32(stmt_out, 0)
  let rc = self.m.sqlite3_prepare_v2(self.handle, sql_ptr, sql_len, stmt_out, 0)
  let stmt = self.m.rt.mem.load_i32(stmt_out)
  self.m.sqlite3_free(sql_ptr)
  self.m.sqlite3_free(stmt_out)
  if rc != SQLITE_OK {
    let msg = read_cstr(self.m.rt.mem, self.m.sqlite3_errmsg(self.handle))
    return Err("sqlite3_prepare_v2 failed (rc=\{rc}): \{msg}")
  }
  Ok({ m: self.m, db_handle: self.handle, handle: stmt, finalized: false, })
}

///|
pub fn Database::query(
  self : Database,
  sql : String,
) -> Result[QueryResult, String] {
  self.query_with(sql, [])
}

///|
pub fn Database::query_with(
  self : Database,
  sql : String,
  params : Array[Value],
) -> Result[QueryResult, String] {
  match self.prepare(sql) {
    Err(e) => Err(e)
    Ok(stmt) => {
      let res = match stmt.bind_all(params) {
        Err(e) => Err(e)
        Ok(_) => stmt.query()
      }
      stmt.finalize()
      res
    }
  }
}

///|
pub fn Database::exec_with(
  self : Database,
  sql : String,
  params : Array[Value],
) -> Result[Unit, String] {
  match self.prepare(sql) {
    Err(e) => Err(e)
    Ok(stmt) => {
      let res = match stmt.bind_all(params) {
        Err(e) => Err(e)
        Ok(_) => stmt.exec()
      }
      stmt.finalize()
      res
    }
  }
}

///|
pub fn Database::serialize(
  self : Database,
  schema~ : String = "main",
) -> Result[Bytes, String] {
  if self.closed {
    return Err("database is closed")
  }
  let (schema_ptr, _) = alloc_cstr(self.m, schema)
  let size_out = self.m.sqlite3_malloc(8)
  self.m.rt.mem.store_i64(size_out, 0L)
  let buf_ptr = self.m.sqlite3_serialize(self.handle, schema_ptr, size_out, 0)
  let size = self.m.rt.mem.load_i64(size_out).to_int()
  self.m.sqlite3_free(schema_ptr)
  self.m.sqlite3_free(size_out)
  if buf_ptr == 0 {
    return Err("sqlite3_serialize returned NULL for schema '\{schema}'")
  }
  let out = read_bytes(self.m.rt.mem, buf_ptr, size)
  self.m.sqlite3_free(buf_ptr)
  Ok(out)
}

///|
pub fn Database::deserialize(
  self : Database,
  data : Bytes,
  schema~ : String = "main",
  read_only~ : Bool = false,
) -> Result[Unit, String] {
  if self.closed {
    return Err("database is closed")
  }
  let buf_ptr = alloc_bytes(self.m, data)
  if buf_ptr == 0 {
    return Err("sqlite3_malloc64 failed for deserialize buffer")
  }
  let (schema_ptr, _) = alloc_cstr(self.m, schema)
  let len = data.length().to_int64()
  let flags = if read_only {
    SQLITE_DESERIALIZE_FREEONCLOSE | SQLITE_DESERIALIZE_READONLY
  } else {
    SQLITE_DESERIALIZE_FREEONCLOSE | SQLITE_DESERIALIZE_RESIZEABLE
  }
  let rc = self.m.sqlite3_deserialize(
    self.handle,
    schema_ptr,
    buf_ptr,
    len,
    len,
    flags,
  )
  self.m.sqlite3_free(schema_ptr)
  if rc != SQLITE_OK {
    self.m.sqlite3_free(buf_ptr)
    let msg = read_cstr(self.m.rt.mem, self.m.sqlite3_errmsg(self.handle))
    return Err("sqlite3_deserialize failed (rc=\{rc}): \{msg}")
  }
  Ok(())
}

///|
pub fn Statement::bind(
  self : Statement,
  index : Int32,
  value : Value,
) -> Result[Unit, String] {
  if self.finalized {
    return Err("statement is finalized")
  }
  let rc = match value {
    Value::Null => self.m.sqlite3_bind_null(self.handle, index)
    Value::Int(v) => self.m.sqlite3_bind_int64(self.handle, index, v)
    Value::Float(v) => self.m.sqlite3_bind_double(self.handle, index, v)
    Value::Text(s) => {
      let (ptr, len) = alloc_cstr(self.m, s)
      let r = self.m.sqlite3_bind_text(
        self.handle,
        index,
        ptr,
        len,
        SQLITE_TRANSIENT,
      )
      self.m.sqlite3_free(ptr)
      r
    }
    Value::Blob(b) => {
      let ptr = alloc_bytes(self.m, b)
      if ptr == 0 {
        return Err("sqlite3_malloc64 failed for bind_blob")
      }
      let r = self.m.sqlite3_bind_blob(
        self.handle,
        index,
        ptr,
        b.length(),
        SQLITE_TRANSIENT,
      )
      self.m.sqlite3_free(ptr)
      r
    }
  }
  if rc != SQLITE_OK {
    let msg = read_cstr(self.m.rt.mem, self.m.sqlite3_errmsg(self.db_handle))
    return Err("sqlite3_bind failed at index \{index} (rc=\{rc}): \{msg}")
  }
  Ok(())
}

///|
pub fn Statement::bind_all(
  self : Statement,
  params : Array[Value],
) -> Result[Unit, String] {
  for i = 0; i < params.length(); i = i + 1 {
    match self.bind(i + 1, params[i]) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  Ok(())
}

///|
pub fn Statement::bind_named(
  self : Statement,
  name : String,
  value : Value,
) -> Result[Unit, String] {
  if self.finalized {
    return Err("statement is finalized")
  }
  let (name_ptr, _) = alloc_cstr(self.m, name)
  let idx = self.m.sqlite3_bind_parameter_index(self.handle, name_ptr)
  self.m.sqlite3_free(name_ptr)
  if idx == 0 {
    return Err("unknown SQL parameter name: \{name}")
  }
  self.bind(idx, value)
}

///|
pub fn Statement::reset(self : Statement) -> Result[Unit, String] {
  if self.finalized {
    return Err("statement is finalized")
  }
  let rc = self.m.sqlite3_reset(self.handle)
  if rc != SQLITE_OK {
    let msg = read_cstr(self.m.rt.mem, self.m.sqlite3_errmsg(self.db_handle))
    return Err("sqlite3_reset failed (rc=\{rc}): \{msg}")
  }
  Ok(())
}

///|
pub fn Statement::clear_bindings(self : Statement) -> Result[Unit, String] {
  if self.finalized {
    return Err("statement is finalized")
  }
  let rc = self.m.sqlite3_clear_bindings(self.handle)
  if rc != SQLITE_OK {
    return Err("sqlite3_clear_bindings failed (rc=\{rc})")
  }
  Ok(())
}

///|
pub fn Statement::query(self : Statement) -> Result[QueryResult, String] {
  if self.finalized {
    return Err("statement is finalized")
  }
  let col_count = self.m.sqlite3_column_count(self.handle)
  let columns : Array[String] = []
  for i = 0; i < col_count; i = i + 1 {
    let name_ptr = self.m.sqlite3_column_name(self.handle, i)
    columns.push(read_cstr(self.m.rt.mem, name_ptr))
  }
  let rows : Array[Array[Value]] = []
  let mut step_err : String? = None
  while true {
    let step_rc = self.m.sqlite3_step(self.handle)
    if step_rc == SQLITE_ROW {
      let row : Array[Value] = []
      for i = 0; i < col_count; i = i + 1 {
        let typ = self.m.sqlite3_column_type(self.handle, i)
        if typ == SQLITE_INTEGER {
          row.push(Value::Int(self.m.sqlite3_column_int64(self.handle, i)))
        } else if typ == SQLITE_FLOAT {
          row.push(Value::Float(self.m.sqlite3_column_double(self.handle, i)))
        } else if typ == SQLITE_TEXT {
          let ptr = self.m.sqlite3_column_text(self.handle, i)
          let len = self.m.sqlite3_column_bytes(self.handle, i)
          let bytes = read_bytes(self.m.rt.mem, ptr, len)
          row.push(Value::Text(@utf8.decode_lossy(bytes[:])))
        } else if typ == SQLITE_BLOB {
          let ptr = self.m.sqlite3_column_blob(self.handle, i)
          let len = self.m.sqlite3_column_bytes(self.handle, i)
          row.push(Value::Blob(read_bytes(self.m.rt.mem, ptr, len)))
        } else {
          row.push(Value::Null)
        }
      }
      rows.push(row)
    } else if step_rc == SQLITE_DONE {
      break
    } else {
      let msg = read_cstr(self.m.rt.mem, self.m.sqlite3_errmsg(self.db_handle))
      step_err = Some("sqlite3_step failed (rc=\{step_rc}): \{msg}")
      break
    }
  }
  let _ = self.m.sqlite3_reset(self.handle)
  match step_err {
    Some(e) => Err(e)
    None => Ok({ columns, rows, })
  }
}

///|
pub fn Statement::exec(self : Statement) -> Result[Unit, String] {
  match self.query() {
    Ok(_) => Ok(())
    Err(e) => Err(e)
  }
}

///|
pub fn Statement::finalize(self : Statement) -> Unit {
  if !self.finalized {
    let _ = self.m.sqlite3_finalize(self.handle)
    self.finalized = true
  }
}
