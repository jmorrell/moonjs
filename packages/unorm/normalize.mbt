// Unicode normalization (UAX 15).
// Ported from .upstream/blood-browser/pkg/unorm/normalize.blood.

///|
fn decode_cp(s : StringView, at : Int32) -> (UInt32, Int32) {
  let u = s[at].to_uint()
  if u >= 0xD800U && u <= 0xDBFFU && at + 1 < s.length() {
    let lo = s[at + 1].to_uint()
    if lo >= 0xDC00U && lo <= 0xDFFFU {
      return (0x10000U + ((u - 0xD800U) << 10) + (lo - 0xDC00U), 2)
    }
  }
  (u, 1)
}

///|
fn write_cp(out : StringBuilder, c : UInt32) -> Unit {
  out.write_char(c.reinterpret_as_int().unsafe_to_char())
}

///|
pub fn nfc(text : String) -> String {
  normalize(text, 1)
}

///|
pub fn nfd(text : String) -> String {
  normalize(text, 2)
}

///|
pub fn nfkc(text : String) -> String {
  normalize(text, 4)
}

///|
pub fn nfkd(text : String) -> String {
  normalize(text, 8)
}

///|
fn quick(text : String, form : Int32) -> Bool {
  let view = text[:]
  let n = view.length()
  let mut last = 0
  let mut at = 0
  while at < n {
    let (c, step) = decode_cp(view, at)
    at += step
    if c < 128U {
      last = 0
      continue
    }
    let rec = norm_rec[norm_of(c)]
    let cc = rec >> 8
    if (rec & form) != 0 || (cc != 0 && last > cc) {
      return false
    }
    last = cc
  }
  true
}

///|
fn expand(c : UInt32, compat : Bool, v : Array[UInt32]) -> Unit {
  if c >= 0xAC00U && c <= 0xD7A3U {
    let s = c - 0xAC00U
    v.push(0x1100U + s / 588U)
    v.push(0x1161U + s % 588U / 28U)
    if s % 28U != 0U {
      v.push(0x11A7U + s % 28U)
    }
    return
  }
  let mut i = decomp_of(c)
  let mut len = decomp[i] >> 8
  let k = decomp[i] & 255
  i += 1
  if compat && k != 0 {
    i += len
    len = k
  }
  if len == 0 {
    v.push(c)
    return
  }
  let end = i + len
  while i < end {
    let mut x = decomp[i].reinterpret_as_uint()
    i += 1
    if x >= 0xD800U && x < 0xDC00U {
      x = 0x10000U +
        ((x - 0xD800U) << 10) +
        (decomp[i].reinterpret_as_uint() - 0xDC00U)
      i += 1
    }
    v.push(x)
  }
}

///|
/// Stable counting sort only on disordered runs. In particular, a long sequence of
/// alternating accents does not make normalization quadratic.
fn reorder(
  v : Array[UInt32],
  start : Int32,
  end : Int32,
  scratch : Array[UInt32],
) -> Unit {
  if end - start <= 24 {
    for i in (start + 1)..<end {
      let c = v[i]
      let cc = combining_class(c).to_int()
      let mut j = i
      while j > start && combining_class(v[j - 1]).to_int() > cc {
        v[j] = v[j - 1]
        j -= 1
      }
      v[j] = c
    }
    return
  }
  let counts = FixedArray::make(256, 0)
  scratch.clear()
  for i in start..<end {
    let c = v[i]
    let cc = combining_class(c).to_int()
    counts[cc] += 1
    scratch.push(c)
  }
  let mut offset = start
  for j in 0..<256 {
    let n = counts[j]
    counts[j] = offset
    offset += n
  }
  for i in 0..<scratch.length() {
    let c = scratch[i]
    let j = combining_class(c).to_int()
    v[counts[j]] = c
    counts[j] += 1
  }
}

///|
fn compose(a : UInt32, b : UInt32) -> UInt32 {
  if a >= 0x1100U && a < 0x1113U && b >= 0x1161U && b < 0x1176U {
    return 0xAC00U + (a - 0x1100U) * 588U + (b - 0x1161U) * 28U
  }
  if a >= 0xAC00U &&
    a <= 0xD7A3U &&
    (a - 0xAC00U) % 28U == 0U &&
    b > 0x11A7U &&
    b < 0x11C3U {
    return a + (b - 0x11A7U)
  }
  if a > 0xFFFFU || b > 0xFFFFU {
    let mut i = 0
    while i < comp_high.length() {
      if comp_high[i] == a && comp_high[i + 1] == b {
        return comp_high[i + 2]
      }
      i += 3
    }
    return 0U
  }
  let key = (a << 16) | b
  let mut lo = 0
  let mut hi = comp_key.length()
  while lo < hi {
    let m = (lo + hi) / 2
    if comp_key[m] < key {
      lo = m + 1
    } else if comp_key[m] > key {
      hi = m
    } else {
      return comp_val[m].reinterpret_as_uint()
    }
  }
  0U
}

///|
fn normalize(text : String, form : Int32) -> String {
  if quick(text, form) {
    return text
  }
  let view = text[:]
  let v : Array[UInt32] = Array(capacity=view.length())
  let mut at = 0
  let vlen = view.length()
  while at < vlen {
    let (c, step) = decode_cp(view, at)
    at += step
    expand(c, form >= 4, v)
  }
  let mut last = 0
  let mut start = 0
  let mut sort = false
  let scratch : Array[UInt32] = []
  for i in 0..<v.length() {
    let cc = combining_class(v[i]).to_int()
    if cc == 0 {
      if sort {
        reorder(v, start, i, scratch)
      }
      start = i + 1
      sort = false
    } else if cc < last {
      sort = true
    }
    last = cc
  }
  let total = v.length()
  if sort {
    reorder(v, start, total, scratch)
  }
  let mut out_len = total
  if (form & 5) != 0 {
    let mut n = 0
    let mut starter = total
    last = 0
    for i in 0..<total {
      let c = v[i]
      let r = norm_rec[norm_of(c)]
      let cc = r >> 8
      if starter < n && (r & 16) != 0 && (last == 0 || last < cc) {
        let x = compose(v[starter], c)
        if x != 0U {
          v[starter] = x
          continue
        }
      }
      if cc == 0 {
        starter = n
      }
      v[n] = c
      n += 1
      last = cc
    }
    out_len = n
  }
  let out = StringBuilder(capacity=text.length())
  for i in 0..<out_len {
    write_cp(out, v[i])
  }
  out.to_string()
}
