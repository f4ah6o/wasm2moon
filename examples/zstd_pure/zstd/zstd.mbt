///|
pub struct Zstd {
  m : @boot.Module
}

///|
pub fn Zstd::new() -> Zstd {
  let m = @boot.Module::new()
  m._initialize()
  { m, }
}

///|
pub fn Zstd::version(self : Zstd) -> Int {
  self.m.zstd_version_number()
}

///|
fn Zstd::write_bytes(self : Zstd, ptr : Int, data : Bytes) -> Unit {
  let mem = self.m.memory().data
  for i = 0; i < data.length(); i = i + 1 {
    mem[ptr + i] = data[i]
  }
}

///|
fn Zstd::read_bytes(self : Zstd, ptr : Int, len : Int) -> Bytes {
  let mem = self.m.memory().data
  Bytes::makei(len, fn(i) { mem[ptr + i] })
}

///|
pub fn Zstd::compress(
  self : Zstd,
  data : Bytes,
  level? : Int = 3,
) -> Result[Bytes, String] {
  let src_len = data.length()
  let alloc_src = if src_len == 0 { 1 } else { src_len }
  let src_ptr = self.m.zstd_alloc(alloc_src)
  if src_ptr == 0 {
    return Err("zstd_alloc failed for src")
  }
  self.write_bytes(src_ptr, data)
  let dst_cap = self.m.zstd_compress_bound(src_len)
  let dst_ptr = self.m.zstd_alloc(dst_cap)
  if dst_ptr == 0 {
    self.m.zstd_free(src_ptr)
    return Err("zstd_alloc failed for dst")
  }
  let res = self.m.zstd_compress(dst_ptr, dst_cap, src_ptr, src_len, level)
  let is_err = self.m.zstd_is_error(res) != 0
  let out = if is_err {
    Err("ZSTD_compress failed: code=\{res}")
  } else {
    Ok(self.read_bytes(dst_ptr, res))
  }
  self.m.zstd_free(src_ptr)
  self.m.zstd_free(dst_ptr)
  out
}

///|
pub fn Zstd::decompress(self : Zstd, data : Bytes) -> Result[Bytes, String] {
  let src_len = data.length()
  if src_len == 0 {
    return Err("empty zstd frame")
  }
  let src_ptr = self.m.zstd_alloc(src_len)
  if src_ptr == 0 {
    return Err("zstd_alloc failed for src")
  }
  self.write_bytes(src_ptr, data)
  let content_size = self.m.zstd_get_frame_content_size(src_ptr, src_len)
  if content_size < 0L {
    self.m.zstd_free(src_ptr)
    return Err("invalid or unknown zstd frame content size: \{content_size}")
  }
  let dst_cap = content_size.to_int()
  let alloc_dst = if dst_cap == 0 { 1 } else { dst_cap }
  let dst_ptr = self.m.zstd_alloc(alloc_dst)
  if dst_ptr == 0 {
    self.m.zstd_free(src_ptr)
    return Err("zstd_alloc failed for dst")
  }
  let res = self.m.zstd_decompress(dst_ptr, dst_cap, src_ptr, src_len)
  let is_err = self.m.zstd_is_error(res) != 0
  let out = if is_err {
    Err("ZSTD_decompress failed: code=\{res}")
  } else {
    Ok(self.read_bytes(dst_ptr, res))
  }
  self.m.zstd_free(src_ptr)
  self.m.zstd_free(dst_ptr)
  out
}
