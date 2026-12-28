// Interned text: every distinct name and string gets one index into `strs`.
// Ported from .upstream/blood-browser/pkg/engine/js/lexer_names.blood.

///|
/// What the parser keeps about a name while it parses.
#derive(Eq, Debug)
pub(all) struct NameInfo {
  /// The first 8 bytes, zero-padded, so most comparisons never touch the text.
  word : UInt64
  /// Newest ref to this name that no closed scope has claimed. Older ones follow through
  /// `Ref.binding`.
  mut pending : UInt32
  /// Innermost open binding of this name. Outer ones follow through `BindExtra.shadow`.
  mut bind : UInt32
}

///|
#derive(Eq, Debug)
pub(all) struct Names {
  /// Open addressing. The high half is the hash, the low half the index plus one.
  mut slots : Array[UInt64]
  mut mask : UInt64
  mut info : Array[NameInfo]
  mut strs : Array[StrRange]
}

///|
pub fn Names::empty() -> Names {
  { slots: [], mask: 0UL, info: [], strs: [] }
}

///|
const IN_EXTRA : UInt32 = 0x8000_0000U

///|
let low_bytes : ReadOnlyArray[UInt64] = [
  0UL, 0xFFUL, 0xFFFFUL, 0xFF_FFFFUL, 0xFFFF_FFFFUL, 0xFF_FFFF_FFFFUL, 0xFFFF_FFFF_FFFFUL,
  0xFF_FFFF_FFFF_FFFFUL, 0xFFFF_FFFF_FFFF_FFFFUL,
]

///|
fn load_u64_le(t : Array[Byte], at : Int) -> UInt64 {
  t[at].to_uint64() |
  (t[at + 1].to_uint64() << 8) |
  (t[at + 2].to_uint64() << 16) |
  (t[at + 3].to_uint64() << 24) |
  (t[at + 4].to_uint64() << 32) |
  (t[at + 5].to_uint64() << 40) |
  (t[at + 6].to_uint64() << 48) |
  (t[at + 7].to_uint64() << 56)
}

///|
fn mix(h : UInt64, w : UInt64) -> UInt64 {
  let x = (h ^ w) * 0x9E37_79B9_7F4A_7C15UL
  x ^ (x >> 32)
}

///|
fn names_new(hint : Int) -> Names {
  let mut cap = if hint <= 64 { 256 } else { 1024 }
  while cap < hint {
    cap = cap * 2
  }
  {
    slots: Array::make(cap, 0UL),
    mask: (cap - 1).to_uint64(),
    info: Array(capacity=cap / 2),
    strs: Array(capacity=cap / 2),
  }
}

///|
fn hash_long(t : Array[Byte], at : Int, len : Int) -> UInt64 {
  let mut h = len.to_uint64()
  let mut i = 0
  while i + 8 < len {
    h = mix(h, load_u64_le(t, at + i))
    i += 8
  }
  mix(h, load_u64_le(t, at + len - 8))
}

///|
fn bytes_range_eq(
  a : Array[Byte],
  a_from : Int,
  b : Array[Byte],
  b_from : Int,
  len : Int,
) -> Bool {
  for i in 0..<len {
    if a[a_from + i] != b[b_from + i] {
      return false
    }
  }
  true
}

///|
/// The index of the text at `at..at + len` of `src`, or of `extra` when `tag` is IN_EXTRA. The
/// buffer it's in must have 8 more bytes after it.
fn names_put(
  n : Names,
  src : Array[Byte],
  extra : Array[Byte],
  tag : UInt32,
  at : Int,
  len : Int,
) -> UInt32 {
  let t = if tag == 0U { src } else { extra }
  let mut word = load_u64_le(t, at)
  let h = if len <= 8 {
    word = word & low_bytes[len]
    mix(len.to_uint64(), word)
  } else {
    hash_long(t, at, len)
  }
  let want = h >> 32
  let mut i = (h & n.mask).to_int()
  let mask_int = n.mask.to_int()
  while true {
    let slot = n.slots[i]
    if slot == 0UL {
      break
    }
    if (slot >> 32) == want {
      let id = ((slot & 0xFFFF_FFFFUL) - 1UL).to_int()
      if n.info[id].word == word {
        let r = n.strs[id]
        if r.len.reinterpret_as_int() == len {
          if len <= 8 {
            return id.reinterpret_as_uint()
          }
          let from = (r.from & 0x7FFF_FFFFU).reinterpret_as_int()
          let same = if r.from >= IN_EXTRA {
            bytes_range_eq(extra, from, t, at, len)
          } else {
            bytes_range_eq(src, from, t, at, len)
          }
          if same {
            return id.reinterpret_as_uint()
          }
        }
      }
    }
    i = (i + 1) & mask_int
  }
  let id = n.strs.length()
  n.slots[i] = (want << 32) | (id + 1).to_uint64()
  n.strs.push({
    from: at.reinterpret_as_uint() | tag,
    len: len.reinterpret_as_uint(),
  })
  n.info.push({ word, pending: NIL, bind: NIL })
  if (id * 2).to_uint64() >= n.mask {
    names_grow(n, src, extra)
  }
  id.reinterpret_as_uint()
}

///|
fn names_grow(n : Names, src : Array[Byte], extra : Array[Byte]) -> Unit {
  let cap = (n.mask.to_int() + 1) * 4
  let slots = Array::make(cap, 0UL)
  let mask = (cap - 1).to_uint64()
  let mask_int = cap - 1
  for id in 0..<n.strs.length() {
    let r = n.strs[id]
    let len = r.len.reinterpret_as_int()
    let at = (r.from & 0x7FFF_FFFFU).reinterpret_as_int()
    let h = if len <= 8 {
      mix(len.to_uint64(), n.info[id].word)
    } else if r.from >= IN_EXTRA {
      hash_long(extra, at, len)
    } else {
      hash_long(src, at, len)
    }
    let mut i = (h & mask).to_int()
    while slots[i] != 0UL {
      i = (i + 1) & mask_int
    }
    slots[i] = ((h >> 32) << 32) | (id + 1).to_uint64()
  }
  n.slots = slots
  n.mask = mask
}

///|
pub fn names_bytes(n : Names) -> UInt64 {
  n.slots.capacity().to_uint64() * 8UL + n.info.capacity().to_uint64() * 16UL
}
