///|
pub fn path_join(a : String, b : String) -> String {
  if a.length() == 0 {
    return b
  }
  if b.length() == 0 {
    return a
  }
  if b.has_prefix("/") {
    return b
  }
  if a.has_suffix("/") {
    a + b
  } else {
    a + "/" + b
  }
}

///|
pub fn path_dirname(p : String) -> String {
  let chars = p.to_array()
  let mut end = chars.length()
  while end > 1 && chars[end - 1] == '/' {
    end -= 1
  }
  let mut idx = end - 1
  while idx >= 0 {
    if chars[idx] == '/' {
      if idx == 0 {
        return "/"
      }
      return slice_chars(chars, 0, idx)
    }
    idx -= 1
  }
  "."
}

///|
pub fn path_basename(p : String) -> String {
  let chars = p.to_array()
  let mut end = chars.length()
  while end > 1 && chars[end - 1] == '/' {
    end -= 1
  }
  let mut idx = end - 1
  while idx >= 0 {
    if chars[idx] == '/' {
      return slice_chars(chars, idx + 1, end)
    }
    idx -= 1
  }
  slice_chars(chars, 0, end)
}

///|
pub fn normalize_path(p : String) -> String {
  let is_abs = p.has_prefix("/")
  let parts : Array[String] = []
  let chars = p.to_array()
  let mut i = 0
  let n = chars.length()
  while i < n {
    while i < n && chars[i] == '/' {
      i += 1
    }
    let start = i
    while i < n && chars[i] != '/' {
      i += 1
    }
    if i > start {
      let seg = slice_chars(chars, start, i)
      if seg == "." {
        continue
      } else if seg == ".." {
        if parts.length() > 0 && parts[parts.length() - 1] != ".." {
          let _ = parts.pop()
        } else if !is_abs {
          parts.push("..")
        }
      } else {
        parts.push(seg)
      }
    }
  }
  let sb = StringBuilder()
  if is_abs {
    sb.write_char('/')
  }
  for idx = 0; idx < parts.length(); idx = idx + 1 {
    if idx > 0 {
      sb.write_char('/')
    }
    sb.write_string(parts[idx])
  }
  let res = sb.to_string()
  if res.length() == 0 {
    if is_abs {
      "/"
    } else {
      "."
    }
  } else {
    res
  }
}

///|
pub fn escape_asm_string(path : String) -> String {
  let sb = StringBuilder(capacity=path.length())
  for ch in path {
    if ch == '\\' {
      sb.write_string("\\\\")
    } else if ch == '"' {
      sb.write_string("\\\"")
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}
