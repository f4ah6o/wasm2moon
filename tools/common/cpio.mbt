///|
pub fn is_gzip(raw : Bytes) -> Bool {
  raw.length() >= 2 && raw[0] == b'\x1f' && raw[1] == b'\x8b'
}

///|
fn parse_hex8(raw : Bytes, offset : Int32) -> Int32? {
  if offset + 8 > raw.length() {
    return None
  }
  let mut acc = 0
  for i = 0; i < 8; i = i + 1 {
    let b = raw[offset + i].to_int()
    let d = if b >= '0'.to_int() && b <= '9'.to_int() {
      b - '0'.to_int()
    } else if b >= 'a'.to_int() && b <= 'f'.to_int() {
      10 + (b - 'a'.to_int())
    } else if b >= 'A'.to_int() && b <= 'F'.to_int() {
      10 + (b - 'A'.to_int())
    } else {
      return None
    }
    acc = (acc << 4) | d
  }
  Some(acc)
}

///|
fn matches_cpio_magic(raw : Bytes, pos : Int32) -> Bool {
  if pos + 6 > raw.length() {
    return false
  }
  raw[pos] == b'0' &&
  raw[pos + 1] == b'7' &&
  raw[pos + 2] == b'0' &&
  raw[pos + 3] == b'7' &&
  raw[pos + 4] == b'0' &&
  (raw[pos + 5] == b'1' || raw[pos + 5] == b'2')
}

///|
fn bytes_slice(raw : Bytes, start : Int32, len : Int32) -> Bytes {
  let out : Array[Byte] = Array(capacity=len)
  for i = 0; i < len; i = i + 1 {
    out.push(raw[start + i])
  }
  Bytes::from_array(out)
}

///|
/// Extract a named entry from a POSIX SVR4 newc/crc (`070701`/`070702`) CPIO archive.
pub fn extract_cpio_entry(raw : Bytes, targets : Array[String]) -> Bytes? {
  let n = raw.length()
  let mut pos = 0
  while pos + 110 <= n {
    if !matches_cpio_magic(raw, pos) {
      break
    }
    let ns = match parse_hex8(raw, pos + 94) {
      Some(v) => v
      None => break
    }
    let fs = match parse_hex8(raw, pos + 54) {
      Some(v) => v
      None => break
    }
    if ns <= 0 || pos + 110 + ns > n {
      break
    }
    let name_bytes = bytes_slice(raw, pos + 110, ns - 1)
    let name = utf8_to_str(name_bytes)
    let ds = (pos + 110 + ns + 3) & -4
    if ds + fs > n {
      break
    }
    for t in targets {
      if name == t {
        return Some(bytes_slice(raw, ds, fs))
      }
    }
    if name == "TRAILER!!!" {
      break
    }
    pos = (ds + fs + 3) & -4
  }
  None
}
