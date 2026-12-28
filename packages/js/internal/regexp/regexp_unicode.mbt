// Character sets, Unicode properties and case mapping for regular expressions.
//
// A set is an inversion list, `Array[UInt32]`: the sorted code points where membership flips. It
// always has an even length, because a set that reaches the last code point ends with `END`.
// Ported from .upstream/blood-browser/pkg/engine/js/regexp_unicode.blood.

///|
/// One past the last code point.
pub const END : UInt32 = 0x110000U

///|
#derive(Eq)
priv enum SetOp {
  Or
  And
  Minus
  Xor
}

///|
/// Both operands walked once.
fn set_op(
  a : ArrayView[UInt32],
  b : ArrayView[UInt32],
  op : SetOp,
) -> Array[UInt32] {
  let alen = a.length()
  let blen = b.length()
  let out : Array[UInt32] = Array(capacity=alen + blen)
  let mut i = 0
  let mut j = 0
  let mut now = false
  while i < alen || j < blen {
    let x = if i < alen { a[i] } else { 0xFFFF_FFFFU }
    let y = if j < blen { b[j] } else { 0xFFFF_FFFFU }
    let at = if x < y { x } else { y }
    if x == at {
      i += 1
    }
    if y == at {
      j += 1
    }
    let in_a = (i & 1) == 1
    let in_b = (j & 1) == 1
    let next = match op {
      Or => in_a || in_b
      And => in_a && in_b
      Minus => in_a && !in_b
      Xor => in_a != in_b
    }
    if next != now {
      out.push(at)
      now = next
    }
  }
  out
}

///|
let whole_set : ReadOnlyArray[UInt32] = [0U, END]

///|
fn set_not(a : ArrayView[UInt32]) -> Array[UInt32] {
  set_op(a, whole_set[:], Xor)
}

///|
/// Adds `lo..=hi`. Ranges in rising order are cheap, others cost a merge.
fn set_add(s : Array[UInt32], lo : UInt32, hi : UInt32) -> Array[UInt32] {
  let n = s.length()
  if n == 0 || s[n - 1] < lo {
    s.push(lo)
    s.push(hi + 1U)
    return s
  }
  if s[n - 1] == lo {
    s[n - 1] = hi + 1U
    return s
  }
  let one : FixedArray[UInt32] = [lo, hi + 1U]
  set_op(s[:], one[:], Or)
}

///|
fn set_has(s : ArrayView[UInt32], c : UInt32) -> Bool {
  let mut lo = 0
  let mut hi = s.length()
  while lo < hi {
    let mid = (lo + hi) >> 1
    if s[mid] <= c {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  (lo & 1) == 1
}

///|
/// The set of a pile of single code points, sorted here.
fn set_of_points(points : Array[UInt32]) -> Array[UInt32] {
  points.sort()
  let out : Array[UInt32] = []
  for c in points {
    let n = out.length()
    if n > 0 && out[n - 1] == c {
      out[n - 1] = c + 1U
    } else if n == 0 || out[n - 1] < c {
      out.push(c)
      out.push(c + 1U)
    }
  }
  out
}

// -- Decoding the tables -----------------------------------------------------------------------

///|
priv struct Varint {
  n : UInt32
  at : Int
}

///|
fn varint(d : BytesView, from : Int) -> Varint {
  let mut n = 0U
  let mut shift = 0
  let mut at = from
  let dlen = d.length()
  while at < dlen {
    let b = d[at].to_uint()
    at += 1
    n = n | ((b & 127U) << shift)
    if b < 128U || shift >= 28 {
      break
    }
    shift += 7
  }
  { n, at }
}

///|
fn inversion(d : BytesView) -> Array[UInt32] {
  let out : Array[UInt32] = []
  let mut at = 0
  let mut c = 0U
  let dlen = d.length()
  while at < dlen {
    let v = varint(d, at)
    c += v.n
    out.push(c)
    at = v.at
  }
  out
}

///|
/// The union of the general categories in `mask`, numbered as in `data_gc_names`.
fn category_set(mask : UInt32) -> Array[UInt32] {
  let d = data_gc[:]
  let out : Array[UInt32] = []
  if mask == 0U {
    return out
  }
  let mut at = 0
  let mut c = 0U
  let mut now = false
  let dlen = d.length()
  while at < dlen {
    let b = d[at].to_uint()
    at += 1
    let mut n = b >> 5
    if n == 0U {
      let v = varint(d, at)
      n = v.n + 8U
      at = v.at
    }
    let next = ((mask >> (b & 31U).reinterpret_as_int()) & 1U) == 1U
    if next != now {
      out.push(c)
      now = next
    }
    c += n
  }
  if now {
    out.push(END)
  }
  out
}

///|
fn script_set(index : Int, extended : Bool) -> Array[UInt32] {
  let d = data_script[:]
  let out : Array[UInt32] = []
  let mut at = 0
  let mut c = 0U
  let dlen = d.length()
  while at < dlen {
    let hit = d[at].to_int() == index
    let v = varint(d, at + 1)
    at = v.at
    if hit {
      out.push(c)
      out.push(c + v.n)
    }
    c += v.n
  }
  if !extended {
    return out
  }
  let e = data_script_ext[:]
  at = 0
  for i in 0..<=index {
    let v = varint(e, at)
    let end = v.at + v.n.reinterpret_as_int()
    if i == index {
      return set_op(out[:], inversion(e[v.at:end])[:], Xor)
    }
    at = end
  }
  out
}

///|
fn binary_set(index : Int) -> Array[UInt32] {
  let d = data_binary[:]
  let mut at = 0
  for i in 0..<=index {
    let base = d[at].to_int()
    let mask = varint(d, at + 1)
    let n = varint(d, mask.at)
    let end = n.at + n.n.reinterpret_as_int()
    if i == index {
      let s = set_op(category_set(mask.n)[:], inversion(d[n.at:end])[:], Xor)
      // A property only ever starts from an earlier one, so this ends.
      return if base == 0 {
        s
      } else {
        set_op(s[:], binary_set(base - 1)[:], Xor)
      }
    }
    at = end
  }
  []
}

///|
/// The position of `name` in a list such as `Adlm|Adlam;Ahom;`.
fn name_index(list : String, name : String) -> Int? {
  let want_len = name.length()
  if want_len == 0 {
    return None
  }
  let mut index = 0
  let mut from = 0
  for i in 0..<list.length() {
    let c = list[i].to_int()
    if c == '|'.to_int() || c == ';'.to_int() {
      if i - from == want_len && list[from:i] == name[:] {
        return Some(index)
      }
      from = i + 1
      if c == ';'.to_int() {
        index += 1
      }
    }
  }
  None
}

///|
fn category_mask(name : String) -> UInt32 {
  let b = data_gc_names
  let want_len = name.length()
  let mut from = 0
  let mut hit = false
  let mut mask = 0U
  let mut digits = false
  for i in 0..<b.length() {
    let c = b[i].to_int()
    if c == '='.to_int() {
      hit = want_len > 0 && i - from == want_len && b[from:i] == name[:]
      digits = true
      mask = 0U
    } else if c == ';'.to_int() {
      if hit {
        return mask
      }
      digits = false
      from = i + 1
    } else if digits {
      mask = mask * 10U + (c - '0'.to_int()).reinterpret_as_uint()
    }
  }
  0U
}

///|
/// `\p{name}` or `\p{name=value}`; `None` when there is no such property of code points.
fn property_set(
  name : String,
  value : String,
  has_value : Bool,
) -> Array[UInt32]? {
  if has_value {
    if name == "General_Category" || name == "gc" {
      let mask = category_mask(value)
      return if mask == 0U { None } else { Some(category_set(mask)) }
    }
    let extended = name == "Script_Extensions" || name == "scx"
    if !extended && name != "Script" && name != "sc" {
      return None
    }
    return match name_index(data_script_names, value) {
      Some(i) => Some(script_set(i, extended))
      None => None
    }
  }
  let mask = category_mask(name)
  if mask != 0U {
    return Some(category_set(mask))
  }
  match name_index(data_binary_names, name) {
    Some(i) => Some(binary_set(i))
    None => None
  }
}

// -- Properties of strings ---------------------------------------------------------------------

///|
/// Characters and longer strings, as a `v` class holds them. `strs` never has a string of one
/// code point; it may have the empty one.
priv struct ClassSet {
  mut set : Array[UInt32]
  mut strs : Array[Array[UInt32]]
  /// Whether the syntax could give strings, which forbids negation whatever the contents.
  mut may : Bool
}

///|
fn emoji_basic(out : ClassSet) -> Unit {
  out.set = set_op(out.set[:], inversion(data_basic_emoji[:])[:], Or)
  let two = inversion(data_basic_emoji_vs[:])
  let mut i = 0
  while i + 1 < two.length() {
    let mut c = two[i]
    let hi = two[i + 1]
    while c < hi {
      out.strs.push([c, 0xFE0FU])
      c += 1U
    }
    i += 2
  }
}

///|
fn emoji_keycap(out : ClassSet) -> Unit {
  let keys : Bytes = b"#*0123456789"
  for i in 0..<keys.length() {
    out.strs.push([keys[i].to_uint(), 0xFE0FU, 0x20E3U])
  }
}

///|
fn emoji_modifier(out : ClassSet) -> Unit {
  let bases = inversion(data_modifier_base[:])
  let mut i = 0
  while i + 1 < bases.length() {
    let mut c = bases[i]
    let hi = bases[i + 1]
    while c < hi {
      let mut m = 0x1F3FBU
      while m < 0x1F400U {
        out.strs.push([c, m])
        m += 1U
      }
      c += 1U
    }
    i += 2
  }
}

///|
fn emoji_flag(out : ClassSet) -> Unit {
  let d = data_flags
  let mut i = 0
  while i + 1 < d.length() {
    out.strs.push([0x1F1A5U + d[i].to_uint(), 0x1F1A5U + d[i + 1].to_uint()])
    i += 2
  }
}

///|
fn emoji_tag(out : ClassSet) -> Unit {
  let d = data_tags
  let mut i = 0
  while i + 5 <= d.length() {
    let s : Array[UInt32] = [0x1F3F4U]
    for k in 0..<5 {
      s.push(0xE0000U + d[i + k].to_uint())
    }
    s.push(0xE007FU)
    out.strs.push(s)
    i += 5
  }
}

///|
fn emoji_zwj(out : ClassSet) -> Unit {
  let letters = inversion(data_zwj_alphabet[:])
  let d = data_zwj
  let now : Array[UInt32] = []
  let mut at = 0
  let dlen = d.length()
  while at < dlen {
    let head = d[at].to_int()
    let keep = head >> 4
    while now.length() > keep {
      let _ = now.pop()
    }
    at += 1
    let add_n = head & 15
    for _ in 0..<add_n {
      now.push(letters[d[at].to_int()])
      at += 1
    }
    out.strs.push(now.copy())
  }
}

///|
/// `\p{RGI_Emoji}` and the other properties of strings. Answers `false` for another name.
fn property_strings(name : String, out : ClassSet) -> Bool {
  out.may = true
  if name == "Basic_Emoji" {
    emoji_basic(out)
  } else if name == "Emoji_Keycap_Sequence" {
    emoji_keycap(out)
  } else if name == "RGI_Emoji_Modifier_Sequence" {
    emoji_modifier(out)
  } else if name == "RGI_Emoji_Flag_Sequence" {
    emoji_flag(out)
  } else if name == "RGI_Emoji_Tag_Sequence" {
    emoji_tag(out)
  } else if name == "RGI_Emoji_ZWJ_Sequence" {
    emoji_zwj(out)
  } else if name == "RGI_Emoji" {
    emoji_basic(out)
    emoji_keycap(out)
    emoji_modifier(out)
    emoji_flag(out)
    emoji_tag(out)
    emoji_zwj(out)
  } else {
    out.may = false
    return false
  }
  true
}

// -- Case --------------------------------------------------------------------------------------

///|
/// What `Canonicalize` changes: `to[i]` for `from[i]`, sorted by `from`. Every other character is
/// its own canonical form.
priv struct CaseMap {
  from : Array[UInt32]
  to : Array[UInt32]
}

///|
/// Simple case folding for the `u` and `v` flags, upper-casing of single code units otherwise.
fn load_case_map(unicode : Bool) -> CaseMap {
  let from : Array[UInt32] = Array(capacity=1600)
  let to : Array[UInt32] = Array(capacity=1600)
  let d = if unicode { data_fold[:] } else { data_upper[:] }
  let n = d.length()
  let mut at = 0
  let mut c = 0U
  while at < n {
    let a = varint(d, at)
    let k = varint(d, a.at)
    let z = varint(d, k.at)
    at = z.at
    c += a.n
    let stride = 1U + (k.n & 1U)
    let delta = if (z.n & 1U) == 0U {
      z.n >> 1
    } else {
      0U - ((z.n + 1U) >> 1)
    }
    let count = k.n >> 1
    let mut i = 0U
    while i < count {
      let x = c + i * stride
      from.push(x)
      to.push(x + delta)
      i += 1U
    }
  }
  { from, to }
}

///|
fn canon(
  from : ArrayView[UInt32],
  to : ArrayView[UInt32],
  c : UInt32,
) -> UInt32 {
  let mut lo = 0
  let mut hi = from.length()
  while lo < hi {
    let mid = (lo + hi) >> 1
    if from[mid] < c {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  if lo < from.length() && from[lo] == c && lo < to.length() {
    to[lo]
  } else {
    c
  }
}

///|
/// The canonical forms of a set's members (MaybeSimpleCaseFolding, with folding tables).
fn canon_set(m : CaseMap, s : ArrayView[UInt32]) -> Array[UInt32] {
  let targets : Array[UInt32] = []
  let gone : Array[UInt32] = []
  let mut k = 0
  let slen = s.length()
  for i in 0..<m.from.length() {
    let c = m.from[i]
    while k < slen && s[k] <= c {
      k += 1
    }
    if (k & 1) == 1 {
      gone.push(c)
      targets.push(m.to[i])
    }
  }
  if gone.is_empty() {
    return s.to_owned()
  }
  set_op(
    set_op(s, set_of_points(gone)[:], Minus)[:],
    set_of_points(targets)[:],
    Or,
  )
}

///|
/// A case map changes membership only at its source points. Walk those
/// points and the set together. If the target lies in the same interval
/// there is no need to binary-search the inversion list.
fn case_delta(
  m : CaseMap,
  s : ArrayView[UInt32],
  first_only : Bool,
) -> Array[UInt32] {
  let mut changes : Array[UInt32] = []
  let mut k = 0
  let slen = s.length()
  for i in 0..<m.from.length() {
    let x = m.from[i]
    while k < slen && s[k] <= x {
      k += 1
    }
    let y = m.to[i]
    if (k == 0 || s[k - 1] <= y) && (k == slen || y < s[k]) {
      continue
    }
    if set_has(s, y) != ((k & 1) != 0) {
      changes = set_add(changes, x, x)
      if first_only {
        break
      }
    }
  }
  changes
}

///|
/// Every character that matches a member of `s` when case is ignored.
fn case_closure(m : CaseMap, s : Array[UInt32]) -> Array[UInt32] {
  // When every mapping preserves membership the set is already closed.
  // Otherwise first canonicalize, then take the inverse image by flipping
  // just the points where membership changes, already in ascending order.
  if case_delta(m, s[:], true).is_empty() {
    return s
  }
  let c = canon_set(m, s[:])
  let changes = case_delta(m, c[:], false)
  if changes.is_empty() {
    return c
  }
  set_op(c[:], changes[:], Xor)
}

///|
/// `case_closure` for a set within ASCII, without the tables: only the Kelvin sign and the long s
/// fold into ASCII, and only with the `u` or `v` flag.
fn case_closure_ascii(s : ArrayView[UInt32], unicode : Bool) -> Array[UInt32] {
  let mut out = s.to_owned()
  let mut c = 'A'.to_uint()
  let end_z = 'Z'.to_uint()
  while c <= end_z {
    let upper = set_has(s, c)
    let lower = set_has(s, c + 32U)
    if upper != lower {
      let other = if upper { c + 32U } else { c }
      out = set_add(out, other, other)
    }
    c += 1U
  }
  if unicode {
    if set_has(out[:], 's'.to_uint()) {
      out = set_add(out, 0x17FU, 0x17FU)
    }
    if set_has(out[:], 'k'.to_uint()) {
      out = set_add(out, 0x212AU, 0x212AU)
    }
  }
  out
}
