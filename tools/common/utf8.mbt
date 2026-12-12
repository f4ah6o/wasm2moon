///|
pub fn str_to_utf8(s : String) -> Bytes {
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
pub fn utf8_to_str(b : Bytes) -> String {
  let sb = StringBuilder(capacity=b.length())
  let n = b.length()
  let mut i = 0
  while i < n {
    let b0 = b[i].to_int()
    if b0 < 0x80 {
      sb.write_char(Int32::unsafe_to_char(b0))
      i += 1
    } else if (b0 & 0xE0) == 0xC0 && i + 1 < n {
      let b1 = b[i + 1].to_int()
      let cp = ((b0 & 0x1F) << 6) | (b1 & 0x3F)
      sb.write_char(Int32::unsafe_to_char(cp))
      i += 2
    } else if (b0 & 0xF0) == 0xE0 && i + 2 < n {
      let b1 = b[i + 1].to_int()
      let b2 = b[i + 2].to_int()
      let cp = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F)
      sb.write_char(Int32::unsafe_to_char(cp))
      i += 3
    } else if (b0 & 0xF8) == 0xF0 && i + 3 < n {
      let b1 = b[i + 1].to_int()
      let b2 = b[i + 2].to_int()
      let b3 = b[i + 3].to_int()
      let cp = ((b0 & 0x07) << 18) |
        ((b1 & 0x3F) << 12) |
        ((b2 & 0x3F) << 6) |
        (b3 & 0x3F)
      sb.write_char(Int32::unsafe_to_char(cp))
      i += 4
    } else {
      sb.write_char('\u{FFFD}')
      i += 1
    }
  }
  sb.to_string()
}

///|
pub fn parse_int_or(s : String, fallback : Int32) -> Int32 {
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
pub fn format_int64_commas(n : Int64) -> String {
  let neg = n < 0L
  let s = (if neg { -n } else { n }).to_string()
  let len = s.length()
  let sb = StringBuilder(capacity=len + len / 3 + 1)
  if neg {
    sb.write_char('-')
  }
  let chars = s.to_array()
  for i = 0; i < len; i = i + 1 {
    if i > 0 && (len - i) % 3 == 0 {
      sb.write_char(',')
    }
    sb.write_char(chars[i])
  }
  sb.to_string()
}

///|
pub fn format_elapsed_ms(ms : Int64) -> String {
  let clamped = if ms < 0L { 0L } else { ms }
  let tenths = (clamped + 50L) / 100L
  let secs = tenths / 10L
  let rem = tenths % 10L
  "\{secs}.\{rem}s"
}

///|
pub fn trim_ascii(s : String) -> String {
  let chars = s.to_array()
  let mut start = 0
  let mut end = chars.length()
  while start < end && is_ws(chars[start]) {
    start += 1
  }
  while end > start && is_ws(chars[end - 1]) {
    end -= 1
  }
  let sb = StringBuilder(capacity=end - start)
  for i = start; i < end; i = i + 1 {
    sb.write_char(chars[i])
  }
  sb.to_string()
}

///|
fn is_ws(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == '\r' || c == '\n'
}

///|
pub fn split_lines(s : String) -> Array[String] {
  let out : Array[String] = []
  let sb = StringBuilder()
  for ch in s {
    if ch == '\n' {
      let line = sb.to_string()
      if line.has_suffix("\r") {
        let chars = line.to_array()
        let trimmed = StringBuilder(capacity=chars.length() - 1)
        for i = 0; i < chars.length() - 1; i = i + 1 {
          trimmed.write_char(chars[i])
        }
        out.push(trimmed.to_string())
      } else {
        out.push(line)
      }
      sb.reset()
    } else {
      sb.write_char(ch)
    }
  }
  let last = sb.to_string()
  if last.length() > 0 {
    out.push(last)
  }
  out
}

///|
pub fn slice_chars(chars : Array[Char], start : Int32, end : Int32) -> String {
  let sb = StringBuilder(capacity=end - start)
  for i = start; i < end; i = i + 1 {
    sb.write_char(chars[i])
  }
  sb.to_string()
}

///|
pub fn tail_string(s : String, max_len : Int32) -> String {
  let chars = s.to_array()
  if chars.length() <= max_len {
    return s
  }
  slice_chars(chars, chars.length() - max_len, chars.length())
}
