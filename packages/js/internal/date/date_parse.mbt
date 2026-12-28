// Date.parse (ECMAScript ISO 8601 + legacy browser formats) and pure TZif/POSIX timezone support.
// Ported from .upstream/blood-browser/pkg/engine/js/date_parse.blood.

///|
priv struct Reader {
  text : BytesView
  mut at : Int32
}

///|
fn Reader::new(text : BytesView) -> Reader {
  { text, at: 0, }
}

///|
fn Reader::peek(self : Reader) -> Byte {
  if self.at < self.text.length() {
    self.text[self.at]
  } else {
    b'\x00'
  }
}

///|
fn Reader::eat(self : Reader, c : Byte) -> Bool {
  if self.peek() != c {
    return false
  }
  self.at += 1
  true
}

///|
fn digit(c : Byte) -> Bool {
  c >= b'0' && c <= b'9'
}

///|
/// Consume all digits but saturate before any intermediate can overflow.
fn Reader::number(self : Reader) -> Int64 {
  let mut v : Int64 = 0L
  while digit(self.peek()) {
    if v < 10000000L {
      v = v * 10L + (self.peek() - b'0').to_int64()
    }
    self.at += 1
  }
  v
}

///|
fn Reader::field(self : Reader, width : Int32, max : Int64) -> Int64? {
  let a = self.at
  let x = self.number()
  if self.at - a != width || x > max {
    None
  } else {
    Some(x)
  }
}

///|
fn Reader::fraction(self : Reader, midnight : Bool) -> Int64? {
  if !digit(self.peek()) {
    return None
  }
  let mut scale : Int64 = 100L
  let mut ms : Int64 = 0L
  while digit(self.peek()) {
    if midnight && self.peek() != b'0' {
      return None
    }
    ms += (self.peek() - b'0').to_int64() * scale
    scale /= 10L
    self.at += 1
  }
  Some(ms)
}

///|
priv struct Stamp {
  mut year : Int64
  mut month : Int64
  mut day : Int64
  mut h : Int64
  mut m : Int64
  mut s : Int64
  mut ms : Int64
  mut offset : Int64?
}

///|
fn Stamp::new() -> Stamp {
  {
    year: 2001L,
    month: 1L,
    day: 1L,
    h: 0L,
    m: 0L,
    s: 0L,
    ms: 0L,
    offset: None,
  }
}

///|
fn Stamp::value(self : Stamp, zone : Zone) -> Double {
  if self.month < 1L ||
    self.month > 12L ||
    self.day < 1L ||
    self.day > 31L ||
    self.h > 24L ||
    self.m > 59L ||
    self.s > 59L ||
    (self.h == 24L && (self.m != 0L || self.s != 0L || self.ms != 0L)) {
    return @num.nan
  }
  let days = make_day(
    self.year.to_double(),
    (self.month - 1L).to_double(),
    self.day.to_double(),
  )
  let t = make_date(
    days,
    make_time(
      self.h.to_double(),
      self.m.to_double(),
      self.s.to_double(),
      self.ms.to_double(),
    ),
  )
  match self.offset {
    Some(off) => clip(t - off.to_double() * 60000.0)
    None => clip(utc(t, zone))
  }
}

///|
fn iso(text : BytesView, zone : Zone) -> Double? {
  let r = Reader::new(text)
  let d = Stamp::new()
  let neg = r.eat(b'-')
  if neg || r.eat(b'+') {
    guard r.field(6, 999999L) is Some(y) else { return None }
    d.year = y
    if neg {
      if d.year == 0L {
        return None
      }
      d.year = 0L - d.year
    }
  } else {
    guard r.field(4, 9999L) is Some(y) else { return None }
    d.year = y
  }
  if r.eat(b'-') {
    guard r.field(2, 12L) is Some(mo) else { return None }
    d.month = mo
    if d.month == 0L {
      return None
    }
    if r.eat(b'-') {
      guard r.field(2, 31L) is Some(da) else { return None }
      d.day = da
      if d.day == 0L {
        return None
      }
    }
  }
  if r.peek() == b'\x00' {
    d.offset = Some(0L)
    return Some(d.value(zone))
  }
  if !r.eat(b'T') && !r.eat(b't') {
    return None
  }
  Some(iso_clock(r, d, zone).unwrap_or(@num.nan))
}

///|
fn iso_clock(r : Reader, d : Stamp, zone : Zone) -> Double? {
  guard r.field(2, 24L) is Some(h) else { return None }
  d.h = h
  if !r.eat(b':') {
    return None
  }
  guard r.field(2, 59L) is Some(m) else { return None }
  d.m = m
  if r.eat(b':') {
    guard r.field(2, 59L) is Some(s) else { return None }
    d.s = s
    if r.eat(b'.') {
      guard r.fraction(d.h == 24L) is Some(ms) else { return None }
      d.ms = ms
    }
  }
  if r.eat(b'Z') || r.eat(b'z') {
    d.offset = Some(0L)
  } else if r.peek() != b'\x00' {
    let neg = r.eat(b'-')
    if !neg && !r.eat(b'+') {
      return None
    }
    let start = r.at
    let mut hh = r.number()
    let mut mm : Int64 = 0L
    if r.at - start == 2 && r.eat(b':') {
      guard r.field(2, 59L) is Some(v) else { return None }
      mm = v
    } else if r.at - start == 4 {
      mm = hh % 100L
      hh /= 100L
    } else {
      return None
    }
    if hh > 23L || mm > 59L {
      return None
    }
    let off = hh * 60L + mm
    d.offset = Some(if neg { 0L - off } else { off })
  }
  if r.peek() != b'\x00' {
    return None
  }
  Some(d.value(zone))
}

///|
fn named_zone(w : String) -> Int64? {
  match w {
    "ut" | "utc" | "gmt" | "z" => Some(0L)
    "edt" => Some(-240L)
    "est" | "cdt" => Some(-300L)
    "cst" | "mdt" => Some(-360L)
    "mst" | "pdt" => Some(-420L)
    "pst" => Some(-480L)
    _ => None
  }
}

///|
fn named_month(w : String) -> Int64 {
  if w.length() < 3 {
    return 0L
  }
  match w[:3] {
    "jan" => 1L
    "feb" => 2L
    "mar" => 3L
    "apr" => 4L
    "may" => 5L
    "jun" => 6L
    "jul" => 7L
    "aug" => 8L
    "sep" => 9L
    "oct" => 10L
    "nov" => 11L
    "dec" => 12L
    _ => 0L
  }
}

///|
fn legacy_offset(r : Reader) -> Int64? {
  let neg = r.peek() == b'-'
  r.at += 1
  let start = r.at
  let mut h = r.number()
  let n = r.at - start
  let mut m : Int64 = 0L
  if r.eat(b':') {
    m = r.number()
    if m > 59L || h > 596522L {
      return None
    }
  } else if n == 3 || n == 4 {
    m = h % 100L
    h /= 100L
  } else if n != 1 && n != 2 {
    return None
  }
  let off = h * 60L + m
  Some(if neg { 0L - off } else { off })
}

///|
fn legacy_clock(r : Reader, d : Stamp, h : Int64) -> Bool {
  d.h = h
  d.m = r.number()
  if r.eat(b':') {
    d.s = r.number()
    if r.eat(b'.') {
      d.ms = r.fraction(false).unwrap_or(1000L)
    }
    if d.ms > 999L {
      return false
    }
  }
  let c = r.peek()
  c == b'\x00' ||
  @num.is_space(c.to_uint()) ||
  c == b'+' ||
  c == b'-' ||
  c == b'z' ||
  c == b'Z'
}

///|
fn legacy(text : BytesView, zone : Zone) -> Double? {
  let r = Reader::new(text)
  let d = Stamp::new()
  let nums : FixedArray[Int64] = [1L, 1L, 1L]
  let mut n = 0
  let mut month : Int64 = 0L
  let mut clock = false
  let mut meridian : Int64 = -1L
  while r.peek() != b'\x00' {
    let c = r.peek()
    if digit(c) {
      let v = r.number()
      if r.eat(b':') {
        if clock || !legacy_clock(r, d, v) {
          return None
        }
        // In the legacy grammar a number that cannot occupy
        // the seconds slot is a date component instead.
        if d.s > 59L {
          if n == 3 {
            return None
          }
          nums[n] = d.s
          n += 1
          d.s = 0L
          d.ms = 0L
        }
        clock = true
      } else {
        if n == 3 {
          return None
        }
        nums[n] = v
        n += 1
        if r.peek() == b'-' {
          r.at += 1
        }
      }
    } else if c == b'(' {
      let mut depth = 1
      r.at += 1
      while depth != 0 && r.peek() != b'\x00' {
        if r.peek() == b'(' {
          depth += 1
        }
        if r.peek() == b')' {
          depth -= 1
        }
        r.at += 1
      }
    } else if c == b'+' || c == b'-' {
      if clock || d.offset == Some(0L) {
        guard legacy_offset(r) is Some(off) else { return None }
        d.offset = Some(off)
      } else if n != 0 {
        return None
      } else {
        r.at += 1
        if r.at == 1 && digit(r.peek()) {
          let v = r.number()
          if r.at == 7 && c == b'-' {
            if v != 0L {
              nums[0] = 0L - v
              n = 1
            }
            if r.peek() == b'-' {
              r.at += 1
            }
          } else {
            r.at = 1
          }
        }
      }
    } else if @num.is_space(c.to_uint()) {
      r.at += 1
    } else if c >= b'A' {
      let sb = StringBuilder(capacity=4)
      let mut wlen = 0
      while r.peek() >= b'A' && !@num.is_space(r.peek().to_uint()) {
        if wlen < 4 {
          let low = r.peek() | b'\x20'
          let clamped = if low < b'\x7F' { low } else { b'\x7F' }
          sb.write_char(clamped.to_char())
          wlen += 1
        }
        r.at += 1
      }
      let w = sb.to_string()
      let mon = named_month(w)
      if mon != 0L {
        month = mon
        if r.peek() == b'-' {
          r.at += 1
        }
      } else if clock && (w == "am" || w == "pm") {
        meridian = if w == "pm" { 12L } else { 0L }
      } else if (n != 0 || clock) && named_zone(w) is Some(off) {
        d.offset = Some(off)
      } else if n != 0 || clock || digit(r.peek()) {
        return None
      }
    } else {
      if c == b')' && (n != 0 || clock) {
        return None
      }
      r.at += 1
    }
  }
  if n == 0 {
    return None
  }
  if meridian >= 0L {
    if d.h > 12L {
      return None
    }
    d.h = d.h % 12L + meridian
  }
  let year_first = nums[0] < 1L || nums[0] > 31L
  if month != 0L {
    d.month = month
    d.year = if year_first { nums[0] } else { nums[1] }
    d.day = if year_first { nums[1] } else { nums[0] }
  } else if year_first {
    d.year = nums[0]
    d.month = nums[1]
    d.day = nums[2]
  } else {
    d.month = nums[0]
    d.day = nums[1]
    d.year = nums[2]
  }
  if d.year >= 0L && d.year <= 99L {
    d.year += if d.year < 50L { 2000L } else { 1900L }
  }
  Some(d.value(zone))
}

///|
/// Parses an ECMAScript ISO or legacy date string (as bytes) using `zone` for local times.
pub fn parse_in(text : BytesView, zone : Zone) -> Double {
  match iso(text, zone) {
    Some(t) => t
    None => legacy(text, zone).unwrap_or(@num.nan)
  }
}

///|
/// Parses an ECMAScript ISO or legacy date string (as bytes) in UTC.
pub fn parse(text : BytesView) -> Double {
  parse_in(text, Zone::utc())
}

///|
fn string_to_numeric_bytes(text : String) -> Bytes {
  Bytes::makei(text.length(), fn(i) {
    let u = text.at(i).to_uint()
    if u <= 255U {
      u.to_byte()
    } else if @num.is_space(u) {
      b' '
    } else {
      b'\xFF'
    }
  })
}

///|
/// Parses a UTF-16 `String` as an ECMAScript date using `zone` for local times.
pub fn parse_str_in(text : String, zone : Zone) -> Double {
  parse_in(string_to_numeric_bytes(text), zone)
}

///|
/// Parses a UTF-16 `String` as an ECMAScript date in UTC.
pub fn parse_str(text : String) -> Double {
  parse_in(string_to_numeric_bytes(text), Zone::utc())
}

// Read the host's TZif bytes here rather than granting engine filesystem
// authority. JS uses Unix seconds, not the leap-second-aware "right" database.

///|
#derive(Eq, Debug)
priv struct Change {
  at : Int64
  offset : Int32
}

///|
#derive(Eq, Debug)
priv struct Rule {
  mut month : Int64
  mut week : Int64
  mut day : Int64
  mut julian : Bool
  mut seconds : Int64
}

///|
fn Rule::new() -> Rule {
  { month: 0L, week: 0L, day: 0L, julian: false, seconds: 7200L, }
}

///|
#derive(Eq, Debug)
priv struct Tail {
  standard : Int32
  summer : Int32
  start : Rule
  end : Rule
}

///|
/// A parsed TZif or fixed-offset time zone.
#derive(Eq, Debug)
pub struct Zone {
  name : String
  priv first : Int32
  priv changes : Array[Change]
  priv tail : Tail?
}

///|
pub impl Default for Zone with fn default() {
  Zone::utc()
}

///|
fn be32(b : BytesView, at : Int32) -> UInt64 {
  let mut v : UInt64 = 0UL
  for i in at..<(at + 4) {
    v = (v << 8) | b[i].to_uint64()
  }
  v
}

///|
priv struct Header {
  count : Int32
  types : Int32
  end : Int32
}

///|
fn header(b : BytesView, at : Int32, width : Int32) -> Header? {
  let len = b.length().to_int64().reinterpret_as_uint64()
  let at64 = at.to_int64().reinterpret_as_uint64()
  let w64 = width.to_int64().reinterpret_as_uint64()
  if at64 + 44UL > len || be32(b, at) != 0x545a6966UL || be32(b, at + 28) != 0UL {
    return None
  }
  let count = be32(b, at + 32)
  let types = be32(b, at + 36)
  let end = at64 +
    44UL +
    count * (w64 + 1UL) +
    types * 6UL +
    be32(b, at + 40) +
    be32(b, at + 20) +
    be32(b, at + 24)
  if types == 0UL || types > 256UL || end > len {
    return None
  }
  Some({ count: count.to_int(), types: types.to_int(), end: end.to_int(), })
}

///|
/// Returns the UTC time zone.
pub fn Zone::utc() -> Zone {
  { name: "UTC", first: 0, changes: [], tail: None, }
}

///|
/// Returns a fixed-offset time zone that is always `minutes` east of UTC.
pub fn Zone::fixed(name : String, minutes : Int64) -> Zone {
  { name, first: (minutes * 60L).to_int(), changes: [], tail: None, }
}

///|
/// Parses a TZif (version 1, 2, 3, or 4) byte stream. `name` is a label, never a path.
pub fn Zone::parse(name : String, b : BytesView) -> Zone? {
  if b.length() > 1048576 {
    return None
  }
  guard header(b, 0, 4) is Some(h0) else { return None }
  let mut h = h0
  let mut width = 4
  let mut at = 44
  if b[4] != b'\x00' {
    if b[4] < b'2' || b[4] > b'4' {
      return None
    }
    width = 8
    at += h.end
    guard header(b, h.end, width) is Some(h2) else { return None }
    h = h2
  }
  let indexes = at + width * h.count
  let base = indexes + h.count
  let offsets : Array[Int32] = Array(capacity=h.types)
  for i in 0..<h.types {
    let v = be32(b, base + i * 6).to_int()
    if v < -86400 || v > 86400 {
      return None
    }
    offsets.push(v)
  }
  let changes : Array[Change] = Array(capacity=h.count)
  for i in 0..<h.count {
    let idx = b[indexes + i].to_int()
    if idx >= h.types {
      return None
    }
    let hi = be32(b, at)
    let s = if width == 4 {
      hi.to_int().to_int64()
    } else {
      ((hi << 32) | be32(b, at + 4)).reinterpret_as_int64()
    }
    if i > 0 && s <= changes[i - 1].at {
      return None
    }
    changes.push({ at: s, offset: offsets[idx], })
    at += width
  }
  let mut tail : Tail? = None
  if width == 8 {
    if b.length() < h.end + 2 || b[h.end] != b'\n' || b[b.length() - 1] != b'\n' {
      return None
    }
    if b.length() > h.end + 2 {
      guard footer(b[h.end + 1:b.length() - 1]) is Some(t) else { return None }
      tail = Some(t)
    }
  }
  Some({ name, first: offsets[0], changes, tail, })
}

///|
/// Returns the UTC offset in seconds (east of UTC) at Unix timestamp `seconds`.
pub fn Zone::offset_at(self : Zone, seconds : Int64) -> Int32 {
  let mut hi = self.changes.length()
  if hi == 0 || seconds > self.changes[hi - 1].at {
    match self.tail {
      Some(t) => return tail_offset(t, seconds)
      None => ()
    }
  }
  let mut lo = 0
  while lo < hi {
    let mid = (lo + hi) / 2
    if seconds < self.changes[mid].at {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  if lo == 0 {
    self.first
  } else {
    self.changes[lo - 1].offset
  }
}

///|
fn designation(r : Reader) -> Bool {
  if r.eat(b'<') {
    while r.peek() != b'\x00' && r.peek() != b'>' {
      r.at += 1
    }
    return r.eat(b'>')
  }
  let begin = r.at
  while (r.peek() | b'\x20') >= b'a' && (r.peek() | b'\x20') <= b'z' {
    r.at += 1
  }
  r.at - begin >= 3
}

///|
fn hms(r : Reader, limit : Int64) -> Int64? {
  let neg = r.eat(b'-')
  if !neg && r.peek() == b'+' {
    r.at += 1
  }
  if !digit(r.peek()) {
    return None
  }
  let h = r.number()
  let m = if r.eat(b':') { r.number() } else { 0L }
  let s = if r.eat(b':') { r.number() } else { 0L }
  if h > limit || m > 59L || s > 59L {
    return None
  }
  let value = h * 3600L + m * 60L + s
  Some(if neg { 0L - value } else { value })
}

///|
fn parse_rule(r : Reader) -> Rule? {
  if !r.eat(b',') {
    return None
  }
  let v = Rule::new()
  if r.eat(b'M') {
    v.month = r.number()
    if v.month < 1L || v.month > 12L || !r.eat(b'.') {
      return None
    }
    v.week = r.number()
    if v.week < 1L || v.week > 5L || !r.eat(b'.') {
      return None
    }
    v.day = r.number()
    if v.day > 6L {
      return None
    }
  } else {
    v.julian = r.eat(b'J')
    if !digit(r.peek()) {
      return None
    }
    v.day = r.number()
    if v.day > 365L || (v.julian && v.day == 0L) {
      return None
    }
  }
  if r.eat(b'/') {
    guard hms(r, 167L) is Some(secs) else { return None }
    v.seconds = secs
  }
  Some(v)
}

///|
fn footer(b : BytesView) -> Tail? {
  let r = Reader::new(b)
  if !designation(r) {
    return None
  }
  guard hms(r, 24L) is Some(base_secs) else { return None }
  let base = (0L - base_secs).to_int()
  if r.at == b.length() {
    return Some({
      standard: base,
      summer: base,
      start: Rule::new(),
      end: Rule::new(),
    })
  }
  if !designation(r) {
    return None
  }
  let summer = if r.peek() == b',' {
    base + 3600
  } else {
    guard hms(r, 24L) is Some(sum_secs) else { return None }
    (0L - sum_secs).to_int()
  }
  guard parse_rule(r) is Some(start) else { return None }
  guard parse_rule(r) is Some(end) else { return None }
  if r.at != b.length() {
    return None
  }
  Some({ standard: base, summer, start, end, })
}

///|
fn transition(y : Int32, rule : Rule, offset : Int32) -> Int64 {
  let day = if rule.month == 0L {
    let mut d = days_from_civil(y, b'\x01', b'\x01') + rule.day
    if rule.julian && (rule.day < 60L || !is_leap(y)) {
      d -= 1L
    }
    d
  } else {
    let m = rule.month.to_byte()
    let first = days_from_civil(y, m, b'\x01')
    let dow = (first % 7L + 11L) % 7L
    let mut delta = (rule.day + 7L - dow) % 7L + 7L * (rule.week - 1L)
    if delta >= days_in_month(y, m).to_int64() {
      delta -= 7L
    }
    first + delta
  }
  day * 86400L + rule.seconds - offset.to_int64()
}

///|
fn tail_offset(t : Tail, seconds : Int64) -> Int32 {
  if t.standard == t.summer ||
    seconds < -9000000000000L ||
    seconds > 9000000000000L {
    return t.standard
  }
  let year = parts(seconds * 1000L).year
  // Include neighbouring years: the rule's local day and its UTC
  // instant need not even be in the same year.
  let mut latest = 0x8000_0000_0000_0000UL.reinterpret_as_int64()
  let mut result = t.standard
  for i in 0..<3 {
    let y = year + i - 1
    let start = transition(y, t.start, t.standard)
    let end = transition(y, t.end, t.summer)
    if start <= seconds && start > latest {
      latest = start
      result = t.summer
    }
    if end <= seconds && end > latest {
      latest = end
      result = t.standard
    }
  }
  result
}

///|
/// Common en-US display names. For other zones formats a `GMT±HH:MM` fallback;
/// the abbreviation in TZif is not a localized long name.
pub fn Zone::label(self : Zone, offset : Int64) -> String {
  match self.name {
    "UTC" | "Etc/UTC" | "" => return "Coordinated Universal Time"
    "GMT" | "Etc/GMT" => return "Greenwich Mean Time"
    _ => ()
  }
  // Winter and summer of 2026 tell which offset is the standard one.
  let w = self.offset_at(1_768_435_200L)
  let s = self.offset_at(1_784_073_600L)
  let standard = (if w < s { w } else { s }).to_int64()
  let name = long_name(self.name, offset > standard)
  if name != "" {
    return name
  }
  let m = (if offset < 0L { 0L - offset } else { offset }) / 60L
  let h = m / 60L
  let r = m % 60L
  let sign = if offset < 0L { "-" } else { "+" }
  let hp = if h < 10L { "0" } else { "" }
  let rp = if r < 10L { "0" } else { "" }
  "GMT\{sign}\{hp}\{h}:\{rp}\{r}"
}
