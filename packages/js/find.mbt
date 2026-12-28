// Text-in-text search: places where the first and the last unit of the pattern
// fit are compared in full. Texts that fit at every step would take quadratic
// time, so those bail out to `Slow` for `search_linear` (KMP).
// Ported from .upstream/blood-browser/pkg/engine/js/find.blood.

///|
/// Where to find it, nowhere, or how far one got before there were too many near
/// misses.
priv enum Find {
  At(UInt32)
  Nowhere
  Slow(UInt32)
}

///|
fn find_bytes(h : ArrayView[Byte], n : ArrayView[Byte], from : UInt32) -> Find {
  let m = n.length()
  let len = h.length()
  let mut i = u32i(from)
  if m == 0 {
    return At(from)
  }
  if i + m > len {
    return Nowhere
  }
  let a = n[0]
  let end = len - m
  if m == 1 {
    while i <= end {
      if h[i] == a {
        return At(i2u32(i))
      }
      i = i + 1
    }
    return Nowhere
  }
  let z = n[m - 1]
  let start = i
  let mut spent = 0UL
  while i <= end {
    if h[i] == a && h[i + m - 1] == z {
      if m == 2 {
        return At(i2u32(i))
      }
      let mut eq = true
      for k = 1; k < m - 1; k = k + 1 {
        if h[i + k] != n[k] {
          eq = false
          break
        }
      }
      if eq {
        return At(i2u32(i))
      }
      spent = spent + m.to_uint64()
      if spent > (i - start).to_uint64() * 8UL + 8192UL {
        return Slow(i2u32(i + 1))
      }
    }
    i = i + 1
  }
  Nowhere
}

///|
fn find_wide(
  h : ArrayView[UInt16],
  n : ArrayView[UInt16],
  from : UInt32,
) -> Find {
  let m = n.length()
  let len = h.length()
  let mut i = u32i(from)
  if m == 0 {
    return At(from)
  }
  if i + m > len {
    return Nowhere
  }
  let a = n[0]
  let end = len - m
  if m == 1 {
    while i <= end {
      if h[i] == a {
        return At(i2u32(i))
      }
      i = i + 1
    }
    return Nowhere
  }
  let z = n[m - 1]
  let start = i
  let mut spent = 0UL
  while i <= end {
    if h[i] == a && h[i + m - 1] == z {
      if m == 2 {
        return At(i2u32(i))
      }
      let mut eq = true
      for k = 1; k < m - 1; k = k + 1 {
        if h[i + k] != n[k] {
          eq = false
          break
        }
      }
      if eq {
        return At(i2u32(i))
      }
      spent = spent + m.to_uint64()
      if spent > (i - start).to_uint64() * 8UL + 8192UL {
        return Slow(i2u32(i + 1))
      }
    }
    i = i + 1
  }
  Nowhere
}

///|
fn Runtime::narrow_view(self : Runtime, c : Chars) -> ArrayView[Byte] {
  self.latin[u32i(c.off):u32i(c.off + c.len)]
}

///|
fn Runtime::wide_view(self : Runtime, c : Chars) -> ArrayView[UInt16] {
  self.wide[u32i(c.off):u32i(c.off + c.len)]
}

///|
fn Runtime::widened(self : Runtime, c : Chars) -> Array[UInt16] {
  let src = self.narrow_view(c)
  let out : Array[UInt16] = Array(capacity=src.length())
  for i = 0; i < src.length(); i = i + 1 {
    out.push(src[i].to_uint16())
  }
  out
}

///|
fn Runtime::narrowed(self : Runtime, c : Chars) -> Array[Byte]? {
  let src = self.wide_view(c)
  let out : Array[Byte] = Array(capacity=src.length())
  for i = 0; i < src.length(); i = i + 1 {
    if src[i] > 255 {
      return None
    }
    out.push(src[i].to_byte())
  }
  Some(out)
}

///|
/// The first place at or after `from` where `pat` stands in `text`.
fn Runtime::find_text(
  self : Runtime,
  text : Chars,
  pat : Chars,
  from : UInt32,
) -> Find {
  if pat.len > text.len {
    return Nowhere
  }
  let res = if text.wide == pat.wide {
    if text.wide {
      find_wide(self.wide_view(text), self.wide_view(pat), from)
    } else {
      find_bytes(self.narrow_view(text), self.narrow_view(pat), from)
    }
  } else if text.wide {
    find_wide(self.wide_view(text), self.widened(pat)[:], from)
  } else {
    match self.narrowed(pat) {
      Some(own) => find_bytes(self.narrow_view(text), own[:], from)
      None => Nowhere
    }
  }
  let scanned = match res {
    At(pos) =>
      if pos >= from {
        (pos - from).to_uint64() + pat.len.to_uint64()
      } else {
        pat.len.to_uint64()
      }
    Slow(pos) =>
      if pos >= from {
        (pos - from).to_uint64() + pat.len.to_uint64()
      } else {
        pat.len.to_uint64()
      }
    Nowhere =>
      if text.len >= from {
        (text.len - from).to_uint64()
      } else {
        0UL
      }
  }
  if scanned >= 64UL {
    self.debit_work(scanned / 16UL)
  }
  res
}
