// Host-delegated ECMA-402 Intl.* implementation (ZERO CLDR tables).
// Delegates formatting/collation/resolution to `self.host_bridge.intl_call(...)`
// with clean pure-MoonBit fallbacks when no host Intl provider is attached.

///|
let ic_names : ReadOnlyArray[String] = [
  "NumberFormat", "DateTimeFormat", "PluralRules", "RelativeTimeFormat", "ListFormat",
  "Collator", "Segmenter", "DisplayNames", "DurationFormat", "Locale",
]

///|
let ic_locale_keys : ReadOnlyArray[String] = [
  "language", "script", "region", "baseName", "calendar", "caseFirst", "collation",
  "firstDayOfWeek", "hourCycle", "numeric", "numberingSystem", "variants",
]

///|
let ic_locale_ext : ReadOnlyArray[String] = [
  "ca", "kf", "co", "fw", "hc", "kn", "nu",
]

///|
let ic_locale_info : ReadOnlyArray[String] = [
  "calendars", "collations", "hourCycles", "numberingSystems", "timeZones", "textInfo",
  "weekInfo",
]

///|
let ic_days : ReadOnlyArray[String] = [
  "mon", "tue", "wed", "thu", "fri", "sat", "sun",
]

///|
fn Runtime::install_intl(self : Runtime) -> Unit {
  let m = self.add_mod({ f: ic_dispatch })
  let intl = self.new_object()
  self.set_tag(intl, "Intl")
  let desc = self.str("IntlLegacyConstructedSymbol")
  let symbol = self.new_symbol(desc)
  self.set_intrinsic(112U, symbol)
  self.define_global("Intl", intl)
  self.install(intl, m, [
    def_method("getCanonicalLocales", 1000U, len=1U),
    def_method("supportedValuesOf", 1001U, len=1U),
  ])
  for n = 0U; n < 10U; n = n + 1U {
    let name = ic_names[u32i(n)]
    let id = n * 100U
    let proto = self.new_object()
    self.set_intrinsic(100U + n, proto)
    self.set_tag(proto, "Intl.\{name}")
    let arity : UInt32 = if n == 9U {
      1U
    } else if n == 7U {
      2U
    } else {
      0U
    }
    let ctor = self.new_ctor(m, id, name, arity, proto)
    let k = self.key(name)
    self.define_flags(intl, k, ctor, HIDDEN)
    if n == 9U {
      self.ic_locale_install(proto, m)
      continue
    }
    self.install(ctor, m, [def_method("supportedLocalesOf", id + 1U, len=1U)])
    self.install(proto, m, [def_method("resolvedOptions", id + 2U)])
    if n == 6U {
      self.ic_segments_install(proto, m)
      continue
    }
    if n == 5U {
      self.install(proto, m, [def_getter("compare", id + 3U)])
      continue
    }
    if n == 7U {
      self.install(proto, m, [def_method("of", id + 3U, len=1U)])
      continue
    }
    if n == 2U {
      self.install(proto, m, [
        def_method("select", id + 3U, len=1U),
        def_method("selectRange", id + 5U, len=2U),
      ])
      continue
    }
    if n == 0U || n == 1U {
      self.install(proto, m, [
        def_getter("format", id + 3U),
        def_method("formatToParts", id + 4U, len=1U),
        def_method("formatRange", id + 5U, len=2U),
        def_method("formatRangeToParts", id + 6U, len=2U),
      ])
      continue
    }
    let fmt_len : UInt32 = if n == 3U { 2U } else { 1U }
    self.install(proto, m, [
      def_method("format", id + 3U, len=fmt_len),
      def_method("formatToParts", id + 4U, len=fmt_len),
    ])
  }
  self.install(self.proto(P_DATE), m, [
    def_method("toLocaleString", 1031U),
    def_method("toLocaleDateString", 1032U),
    def_method("toLocaleTimeString", 1033U),
  ])
  self.install(self.proto(P_NUMBER), m, [def_method("toLocaleString", 1020U)])
  self.install(self.proto(P_BIGINT), m, [def_method("toLocaleString", 1021U)])
  self.install(self.proto(P_STRING), m, [
    def_method("localeCompare", 1012U, len=1U),
    def_method("toLocaleLowerCase", 1010U),
    def_method("toLocaleUpperCase", 1011U),
  ])
}

///|
fn Runtime::ic_locale_install(
  self : Runtime,
  p : Value,
  m : UInt32,
) -> Unit {
  self.install(p, m, [
    def_method("toString", 910U),
    def_method("maximize", 911U),
    def_method("minimize", 912U),
  ])
  for i = 0; i < ic_locale_keys.length(); i = i + 1 {
    self.install(p, m, [def_getter(ic_locale_keys[i], 920U + i2u32(i))])
  }
  for i = 0; i < ic_locale_info.length(); i = i + 1 {
    let k = ic_locale_info[i]
    let cap = "\{@unorm.upper(k[:1].to_owned())}\{k[1:].to_owned()}"
    self.install(p, m, [
      def_getter(k, 940U + i2u32(i)),
      def_method("get\{cap}", 940U + i2u32(i)),
    ])
  }
}

///|
fn Runtime::ic_segments_install(
  self : Runtime,
  p : Value,
  m : UInt32,
) -> Unit {
  self.install(p, m, [def_method("segment", 603U, len=1U)])
  let segments = self.new_object()
  self.set_intrinsic(110U, segments)
  self.install(segments, m, [
    def_method("containing", 610U, len=1U),
    def_method("@@iterator", 611U),
  ])
  let iter = self.new_object_with(self.proto(P_ITERATOR), CLASS_OBJECT, 0U)
  self.set_intrinsic(111U, iter)
  self.set_tag(iter, "Segmenter String Iterator")
  self.install(iter, m, [def_method("next", 612U)])
}

///|
fn ic_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let result = try {
    rt.ic_call(id, { base, argc })
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = result
  true
}

// ---------------------------------------------------------------------------
// Tiny timezone helpers required by Temporal (ZERO CLDR tables)
// ---------------------------------------------------------------------------

///|
fn ic_pad2(n : Int) -> String {
  if n < 10 {
    "0\{n}"
  } else {
    n.to_string()
  }
}

///|
fn ic_offset_name(minutes : Int, colon : Bool) -> String {
  let sign = if minutes < 0 { "-" } else { "+" }
  let mag = if minutes < 0 { 0 - minutes } else { minutes }
  let h = mag / 60
  let m = mag % 60
  if !colon {
    if m == 0 {
      return "\{sign}\{h}"
    }
    return "\{sign}\{h}:\{ic_pad2(m)}"
  }
  "\{sign}\{ic_pad2(h)}:\{ic_pad2(m)}"
}

///|
fn ic_ascii_digits(s : String) -> Bool {
  if s.length() == 0 {
    return false
  }
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c < 48 || c > 57 {
      return false
    }
  }
  true
}

///|
fn ic_parse_uint(s : String) -> Int? {
  if !ic_ascii_digits(s) || s.length() > 9 {
    return None
  }
  let mut v = 0
  for i = 0; i < s.length(); i = i + 1 {
    v = v * 10 + (s.code_unit_at(i).to_int() - 48)
  }
  Some(v)
}

///|
fn ic_fixed_zone(name : String) -> Int {
  let len = name.length()
  if len == 0 {
    return 2000
  }
  let c0 = name.code_unit_at(0).to_int()
  if c0 == 43 || c0 == 45 {
    // Parse ±HH, ±HHMM, ±HH:MM
    if len != 3 && len != 5 && !(len == 6 && name.code_unit_at(3).to_int() == 58) {
      return 2000
    }
    let h_str = name[1:3].to_owned()
    let m_str = if len == 3 {
      "00"
    } else if len == 5 {
      name[3:5].to_owned()
    } else {
      name[4:6].to_owned()
    }
    let h = match ic_parse_uint(h_str) {
      Some(x) => x
      None => return 2000
    }
    let m = match ic_parse_uint(m_str) {
      Some(x) => x
      None => return 2000
    }
    if h >= 24 || m >= 60 {
      return 2000
    }
    let total = h * 60 + m
    return if c0 == 45 { 0 - total } else { total }
  }
  let low = tp_ascii_lower(name)
  if low == "utc" ||
    low == "etc/utc" ||
    low == "etc/gmt" ||
    low == "gmt" ||
    low == "etc/gmt+0" ||
    low == "etc/gmt-0" ||
    low == "etc/gmt0" ||
    low == "gmt+0" ||
    low == "gmt-0" ||
    low == "gmt0" ||
    low == "z" {
    return 0
  }
  if low.has_prefix("etc/gmt+") || low.has_prefix("etc/gmt-") {
    let sign = low.code_unit_at(7).to_int()
    let rest = low[8:].to_owned()
    match ic_parse_uint(rest) {
      Some(n) => {
        let max_h = if sign == 43 { 12 } else { 14 }
        if n > 0 && n <= max_h && rest == n.to_string() {
          // POSIX Etc/GMT+N is West of UTC (negative offset)
          return if sign == 43 { 0 - n * 60 } else { n * 60 }
        }
      }
      None => ()
    }
  }
  2000
}

///|
fn ic_zone_id(name : String) -> Int {
  let fixed = ic_fixed_zone(name)
  if fixed != 2000 {
    return fixed
  }
  0
}

///|
fn ic_offset(zone : Int, _ms : Int64) -> Int {
  if zone < 2000 {
    zone
  } else {
    0
  }
}

///|
fn Runtime::ic_zone(self : Runtime, o : Value) -> String raise Throw {
  let v = if o.is_undefined() {
    val_undefined
  } else {
    self.get_str(o, "timeZone")
  }
  if v.is_undefined() {
    return if self.date_zone.name == "" { "UTC" } else { self.date_zone.name }
  }
  let raw = self.to_text(v)
  self.ic_zone_text(raw)
}

///|
fn Runtime::ic_zone_text(self : Runtime, raw : String) -> String raise Throw {
  let low = tp_ascii_lower(raw)
  if low == "utc" ||
    low == "etc/utc" ||
    low == "etc/uct" ||
    low == "etc/gmt" ||
    low == "etc/gmt0" ||
    low == "etc/gmt+0" ||
    low == "etc/gmt-0" ||
    low == "etc/greenwich" ||
    low == "etc/universal" ||
    low == "etc/zulu" ||
    low == "gmt" ||
    low == "gmt0" ||
    low == "gmt+0" ||
    low == "gmt-0" ||
    low == "uct" ||
    low == "universal" ||
    low == "zulu" {
    return "UTC"
  }
  if low.has_prefix("+") || low.has_prefix("-") {
    let off = ic_fixed_zone(low)
    if off != 2000 {
      return ic_offset_name(off, true)
    }
    raise self.range_error("Invalid time zone")
  }
  if low.has_prefix("etc/gmt+") || low.has_prefix("etc/gmt-") {
    let sign = low.code_unit_at(7).to_int()
    let rest = low[8:].to_owned()
    match ic_parse_uint(rest) {
      Some(n) => {
        let max_h = if sign == 43 { 12 } else { 14 }
        if n > 0 && n <= max_h && rest == n.to_string() {
          return "Etc/GMT\{low[7:].to_owned()}"
        }
      }
      None => ()
    }
    raise self.range_error("Invalid time zone")
  }
  if self.date_zone.name != "" && tp_ascii_lower(self.date_zone.name) == low {
    return self.date_zone.name
  }
  match self.call_host_intl("Intl.canonicalTimeZone", "", "{}", raw) {
    IntlResult::Ok(canon) => if canon != "" { return canon }
    IntlResult::Unsupported | IntlResult::Undefined | IntlResult::Err(_) => ()
  }
  raise self.range_error("Invalid time zone")
}

// ---------------------------------------------------------------------------
// BCP47 locale tag validation & canonicalization (ZERO CLDR tables)
// ---------------------------------------------------------------------------

///|
fn ic_ascii_letters(s : String) -> Bool {
  if s.length() == 0 {
    return false
  }
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int() | 32
    if c < 97 || c > 122 {
      return false
    }
  }
  true
}

///|
fn ic_ascii_alnum(s : String) -> Bool {
  if s.length() == 0 {
    return false
  }
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    let low = c | 32
    if !((c >= 48 && c <= 57) || (low >= 97 && low <= 122)) {
      return false
    }
  }
  true
}

///|
fn ic_ascii_upper(s : String) -> String {
  let sb = StringBuilder(capacity=s.length())
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c >= 97 && c <= 122 {
      sb.write_char((c - 32).unsafe_to_char())
    } else {
      sb.write_char(c.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
fn ic_ascii_title(s : String) -> String {
  if s.length() == 0 {
    return ""
  }
  let sb = StringBuilder(capacity=s.length())
  let c0 = s.code_unit_at(0).to_int()
  let first = if c0 >= 97 && c0 <= 122 { c0 - 32 } else { c0 }
  sb.write_char(first.unsafe_to_char())
  for i = 1; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    let ch = if c >= 65 && c <= 90 { c + 32 } else { c }
    sb.write_char(ch.unsafe_to_char())
  }
  sb.to_string()
}

///|
fn ic_region(s : String) -> Bool {
  (s.length() == 2 && ic_ascii_letters(s)) ||
  (s.length() == 3 && ic_ascii_digits(s))
}

///|
fn ic_split_char(s : String, sep : Int) -> Array[String] {
  let out : Array[String] = []
  let len = s.length()
  let mut start = 0
  for i = 0; i <= len; i = i + 1 {
    if i == len || s.code_unit_at(i).to_int() == sep {
      out.push(s[start:i].to_owned())
      start = i + 1
    }
  }
  out
}

///|
fn ic_str_cmp(a : String, b : String) -> Int {
  let la = a.length()
  let lb = b.length()
  let n = if la < lb { la } else { lb }
  for i = 0; i < n; i = i + 1 {
    let ca = a.code_unit_at(i).to_int()
    let cb = b.code_unit_at(i).to_int()
    if ca != cb {
      return if ca < cb { -1 } else { 1 }
    }
  }
  if la < lb {
    -1
  } else if la > lb {
    1
  } else {
    0
  }
}

///|
fn ic_contains_str(list : Array[String], needle : String) -> Bool {
  for i = 0; i < list.length(); i = i + 1 {
    if list[i] == needle {
      return true
    }
  }
  false
}

///|
fn ic_in_space_list(list : String, item : String) -> Bool {
  let parts = ic_split_char(list, 32)
  ic_contains_str(parts, item)
}

///|
fn ic_type_valid(s : String) -> Bool {
  if s.length() == 0 || s.length() > 255 {
    return false
  }
  let parts = ic_split_char(s, 45)
  for i = 0; i < parts.length(); i = i + 1 {
    let sub = parts[i]
    if sub.length() < 3 || sub.length() > 8 || !ic_ascii_alnum(sub) {
      return false
    }
  }
  true
}

///|
fn ic_canon(input : String) -> String {
  let len = input.length()
  if len == 0 || len > 512 {
    return ""
  }
  for i = 0; i < len; i = i + 1 {
    let c = input.code_unit_at(i).to_int()
    let low = c | 32
    if !(c == 45 || (c >= 48 && c <= 57) || (low >= 97 && low <= 122)) {
      return ""
    }
  }
  let p = ic_split_char(tp_ascii_lower(input), 45)
  for i = 0; i < p.length(); i = i + 1 {
    if p[i].length() == 0 || p[i].length() > 8 {
      return ""
    }
  }
  if p[0].length() < 2 || p[0].length() == 4 || !ic_ascii_letters(p[0]) {
    return ""
  }
  let sb = StringBuilder(capacity=len)
  sb.write_string(p[0])
  let mut i = 1
  // Optional extlang (3 letters) is rejected in UTS 35 Unicode locale IDs except
  // when parsed as standard language; skip straight to script (4 letters).
  if i < p.length() && p[i].length() == 4 && ic_ascii_letters(p[i]) {
    sb.write_char('-')
    sb.write_string(ic_ascii_title(p[i]))
    i = i + 1
  }
  if i < p.length() && ic_region(p[i]) {
    sb.write_char('-')
    sb.write_string(ic_ascii_upper(p[i]))
    i = i + 1
  }
  let variants : Array[String] = []
  while i < p.length() && p[i].length() != 1 {
    let s = p[i]
    let c0 = s.code_unit_at(0).to_int()
    if s.length() < 5 && !(s.length() == 4 && c0 >= 48 && c0 <= 57) {
      return ""
    }
    if ic_contains_str(variants, s) {
      return ""
    }
    variants.push(s)
    i = i + 1
  }
  variants.sort_by(ic_str_cmp)
  for j = 0; j < variants.length(); j = j + 1 {
    sb.write_char('-')
    sb.write_string(variants[j])
  }
  let extensions : Array[String] = []
  let singles : Array[String] = []
  let mut priv_tail = ""
  while i < p.length() {
    let key = p[i]
    if key.length() != 1 || ic_contains_str(singles, key) {
      return ""
    }
    singles.push(key)
    i = i + 1
    let start = i
    if key == "x" {
      while i < p.length() {
        i = i + 1
      }
      if i == start {
        return ""
      }
      let tb = StringBuilder()
      tb.write_string("-x")
      for j = start; j < i; j = j + 1 {
        tb.write_char('-')
        tb.write_string(p[j])
      }
      priv_tail = tb.to_string()
      break
    }
    while i < p.length() && p[i].length() != 1 {
      i = i + 1
    }
    if i == start {
      return ""
    }
    if key == "u" {
      let attrs : Array[String] = []
      let mut j = start
      while j < i && p[j].length() > 2 {
        if !ic_contains_str(attrs, p[j]) {
          attrs.push(p[j])
        }
        j = j + 1
      }
      attrs.sort_by(ic_str_cmp)
      let kvs : Array[(String, String)] = []
      let seen_keys : Array[String] = []
      while j < i {
        if p[j].length() != 2 {
          return ""
        }
        let uk = p[j]
        j = j + 1
        let val_start = j
        while j < i && p[j].length() > 2 {
          j = j + 1
        }
        if !ic_contains_str(seen_keys, uk) {
          seen_keys.push(uk)
          let vb = StringBuilder()
          for k = val_start; k < j; k = k + 1 {
            if k == val_start && j == val_start + 1 && p[k] == "true" {
              continue
            }
            vb.write_char('-')
            vb.write_string(p[k])
          }
          kvs.push((uk, vb.to_string()))
        }
      }
      kvs.sort_by(fn(a, b) { ic_str_cmp(a.0, b.0) })
      let ub = StringBuilder()
      ub.write_string("u")
      for k = 0; k < attrs.length(); k = k + 1 {
        ub.write_char('-')
        ub.write_string(attrs[k])
      }
      for k = 0; k < kvs.length(); k = k + 1 {
        ub.write_char('-')
        ub.write_string(kvs[k].0)
        ub.write_string(kvs[k].1)
      }
      extensions.push(ub.to_string())
    } else {
      let eb = StringBuilder()
      eb.write_string(key)
      for j = start; j < i; j = j + 1 {
        if p[j].length() < 2 {
          return ""
        }
        eb.write_char('-')
        eb.write_string(p[j])
      }
      extensions.push(eb.to_string())
    }
  }
  extensions.sort_by(ic_str_cmp)
  for j = 0; j < extensions.length(); j = j + 1 {
    sb.write_char('-')
    sb.write_string(extensions[j])
  }
  sb.write_string(priv_tail)
  sb.to_string()
}

///|
fn ic_base(tag : String) -> String {
  let parts = ic_split_char(tag, 45)
  let sb = StringBuilder(capacity=tag.length())
  for i = 0; i < parts.length(); i = i + 1 {
    if i > 0 && parts[i].length() == 1 {
      break
    }
    if i > 0 {
      sb.write_char('-')
    }
    sb.write_string(parts[i])
  }
  sb.to_string()
}

///|
fn ic_subtags(base_name : String) -> Array[String] {
  let a = ic_split_char(base_name, 45)
  let mut i = 1
  let mut script = ""
  let mut country = ""
  if i < a.length() && a[i].length() == 4 && ic_ascii_letters(a[i]) {
    script = a[i]
    i = i + 1
  }
  if i < a.length() && ic_region(a[i]) {
    country = a[i]
    i = i + 1
  }
  let vb = StringBuilder()
  for j = i; j < a.length(); j = j + 1 {
    if j > i {
      vb.write_char('-')
    }
    vb.write_string(a[j])
  }
  [a[0], script, country, vb.to_string()]
}

///|
fn ic_write_tag(parts : Array[String], rest : String) -> String {
  let sb = StringBuilder()
  sb.write_string(parts[0])
  for i = 1; i < parts.length(); i = i + 1 {
    if parts[i] != "" {
      sb.write_char('-')
      sb.write_string(parts[i])
    }
  }
  sb.write_string(rest)
  sb.to_string()
}

///|
fn ic_ext(tag : String, key : String) -> String {
  let parts = ic_split_char(tag, 45)
  let mut in_u = false
  let mut i = 1
  while i < parts.length() {
    if parts[i].length() == 1 {
      in_u = parts[i] == "u"
      i = i + 1
      continue
    }
    if in_u && parts[i] == key {
      let sb = StringBuilder()
      let mut j = i + 1
      while j < parts.length() && parts[j].length() > 2 {
        if j > i + 1 {
          sb.write_char('-')
        }
        sb.write_string(parts[j])
        j = j + 1
      }
      let v = sb.to_string()
      return if v == "" { "true" } else { v }
    }
    i = i + 1
  }
  ""
}

///|
fn Runtime::ic_tag(self : Runtime, x : Value) -> String raise Throw {
  if self.is_state(x, STATE_INTL + 9U) {
    return self.to_mbt_string(self.hidden(x, 1U))
  }
  if !x.is_string() && !x.is_object() {
    raise self.type_error("Language tag must be a string or Locale")
  }
  let s = self.to_text(x)
  let canon = ic_canon(s)
  if canon == "" {
    raise self.range_error("Invalid language tag: \{s}")
  }
  canon
}

///|
fn Runtime::ic_locales(self : Runtime, x : Value) -> Array[String] raise Throw {
  if x.is_undefined() {
    return []
  }
  if x.is_string() || self.is_state(x, STATE_INTL + 9U) {
    return [self.ic_tag(x)]
  }
  let o = self.to_object(x)
  let len = self.length_of(o)
  let max_locales = if self.max_allowed_array_len() < 100_000UL {
    self.max_allowed_array_len()
  } else {
    100_000UL
  }
  let out : Array[String] = []
  let seen : Set[String] = Set([])
  let mut i = 0UL
  while i < len {
    if ((i + 1UL) & 255UL) == 0UL {
      self.poll_work(64UL)
    }
    let key = self.key_at(i)
    if self.has(o, key) {
      let item = self.get(o, key)
      if !item.is_string() && !item.is_object() {
        raise self.type_error("Language ID should be string or object")
      }
      let tag = self.ic_tag(item)
      if !seen.contains(tag) {
        if out.length().to_uint64() >= max_locales {
          raise self.range_error("Locale list too large")
        }
        seen.insert(tag)
        out.push(tag)
      }
    }
    i = i + 1UL
  }
  out
}

// ---------------------------------------------------------------------------
// JSON serialization & parsing helpers for host Intl delegation
// ---------------------------------------------------------------------------

///|
fn ic_json_escape(sb : StringBuilder, s : String) -> Unit {
  sb.write_char('"')
  for i = 0; i < s.length(); i = i + 1 {
    let u = s.code_unit_at(i).to_int()
    if u == 34 {
      sb.write_string("\\\"")
    } else if u == 92 {
      sb.write_string("\\\\")
    } else if u == 8 {
      sb.write_string("\\b")
    } else if u == 12 {
      sb.write_string("\\f")
    } else if u == 10 {
      sb.write_string("\\n")
    } else if u == 13 {
      sb.write_string("\\r")
    } else if u == 9 {
      sb.write_string("\\t")
    } else if u < 32 {
      let hex = "0123456789abcdef"
      sb.write_string("\\u00")
      sb.write_char(hex.code_unit_at((u >> 4) & 15).to_int().unsafe_to_char())
      sb.write_char(hex.code_unit_at(u & 15).to_int().unsafe_to_char())
    } else {
      sb.write_char(u.unsafe_to_char())
    }
  }
  sb.write_char('"')
}

///|
fn ic_json_pair(a : String, b : String) -> String {
  let sb = StringBuilder()
  sb.write_char('[')
  ic_json_escape(sb, a)
  sb.write_char(',')
  ic_json_escape(sb, b)
  sb.write_char(']')
  sb.to_string()
}

///|
fn Runtime::call_host_intl(
  self : Runtime,
  op : String,
  locale : String,
  opts_json : String,
  value : String,
) -> IntlResult raise Throw {
  let work = 16UL + (opts_json.length() + value.length()).to_uint64() / 16UL
  self.poll_work(work)
  match self.host_bridge.intl_call(op, locale, opts_json, value) {
    IntlResult::Err(msg) =>
      if msg.has_prefix("TypeError:") {
        raise self.type_error(msg[10:].to_owned())
      } else {
        raise self.range_error(msg)
      }
    IntlResult::Ok(s) => {
      self.check_string_len(s.length().to_uint64(), true)
      IntlResult::Ok(s)
    }
    other => other
  }
}

///|
fn Runtime::ic_host_str(
  self : Runtime,
  op : String,
  locale : String,
  opts_json : String,
  value : String,
) -> Value? raise Throw {
  match self.call_host_intl(op, locale, opts_json, value) {
    IntlResult::Ok(s) => Some(self.str(s))
    IntlResult::Undefined => Some(val_undefined)
    IntlResult::Unsupported | IntlResult::Err(_) => None
  }
}

///|
fn Runtime::ic_host_json(
  self : Runtime,
  op : String,
  locale : String,
  opts_json : String,
  value : String,
) -> Value? raise Throw {
  match self.call_host_intl(op, locale, opts_json, value) {
    IntlResult::Ok(s) => {
      let bytes = string_to_wtf8_bytes(s)
      Some(self.json_parse(bytes, val_undefined))
    }
    IntlResult::Unsupported | IntlResult::Undefined | IntlResult::Err(_) => None
  }
}

///|
fn Runtime::ic_allowed_option_keys(n : UInt32) -> ReadOnlyArray[String] {
  match n {
    0U =>
      [
        "localeMatcher", "numberingSystem", "style", "currency",
        "currencyDisplay", "currencySign", "unit", "unitDisplay",
        "minimumIntegerDigits", "minimumFractionDigits",
        "maximumFractionDigits", "minimumSignificantDigits",
        "maximumSignificantDigits", "roundingPriority", "roundingIncrement",
        "roundingMode", "trailingZeroDisplay", "notation", "compactDisplay",
        "useGrouping", "signDisplay",
      ]
    1U =>
      [
        "localeMatcher", "calendar", "numberingSystem", "hour12", "hourCycle",
        "timeZone", "weekday", "era", "year", "month", "day", "dayPeriod",
        "hour", "minute", "second", "fractionalSecondDigits", "timeZoneName",
        "formatMatcher", "dateStyle", "timeStyle",
      ]
    2U =>
      [
        "localeMatcher", "type", "minimumIntegerDigits",
        "minimumFractionDigits", "maximumFractionDigits",
        "minimumSignificantDigits", "maximumSignificantDigits",
        "roundingPriority", "roundingIncrement", "roundingMode",
        "trailingZeroDisplay", "notation",
      ]
    3U => ["localeMatcher", "numeric", "style", "numberingSystem"]
    4U => ["localeMatcher", "type", "style"]
    5U =>
      [
        "localeMatcher", "usage", "sensitivity", "ignorePunctuation",
        "numeric", "caseFirst", "collation",
      ]
    6U => ["localeMatcher", "granularity"]
    7U => ["localeMatcher", "style", "type", "languageDisplay", "fallback"]
    _ =>
      [
        "localeMatcher", "numberingSystem", "style", "years", "yearsDisplay",
        "months", "monthsDisplay", "weeks", "weeksDisplay", "days",
        "daysDisplay", "hours", "hoursDisplay", "minutes", "minutesDisplay",
        "seconds", "secondsDisplay", "milliseconds", "millisecondsDisplay",
        "microseconds", "microsecondsDisplay", "nanoseconds",
        "nanosecondsDisplay", "fractionalDigits",
      ]
  }
}

///|
fn ic_is_numeric_option(k : String) -> Bool {
  k == "minimumIntegerDigits" ||
  k == "minimumFractionDigits" ||
  k == "maximumFractionDigits" ||
  k == "minimumSignificantDigits" ||
  k == "maximumSignificantDigits" ||
  k == "roundingIncrement" ||
  k == "fractionalSecondDigits" ||
  k == "fractionalDigits"
}

///|
fn ic_is_bool_option(k : String, n : UInt32) -> Bool {
  k == "hour12" || k == "ignorePunctuation" || (k == "numeric" && n == 5U)
}

///|
fn Runtime::ic_option_text(self : Runtime, v : Value) -> String raise Throw {
  let s = self.to_text(v)
  self.check_string_len(s.length().to_uint64(), true)
  if s.length() > 256 {
    raise self.range_error("Invalid Intl option value")
  }
  s
}

///|
fn Runtime::ic_options_json(
  self : Runtime,
  opts : Value,
  n : UInt32,
) -> String raise Throw {
  if opts.is_undefined() {
    if n == 7U {
      raise self.type_error("Intl.DisplayNames requires an options object")
    }
    return "{}"
  }
  if !opts.is_object() &&
    (opts.is_null() || (n != 0U && n != 1U && n != 3U && n != 5U)) {
    raise self.type_error("Invalid options object")
  }
  let obj = if opts.is_object() { opts } else { self.to_object(opts) }
  let allowed = Runtime::ic_allowed_option_keys(n)
  let sb = StringBuilder()
  sb.write_char('{')
  let mut first = true
  let mut lm_val = ""
  let mut type_val = ""
  let mut style_val = ""
  let mut gran_val = ""
  let mut tz_val : String? = None
  let mut currency_val = ""
  let mut min_frac : Double? = None
  let mut max_frac : Double? = None
  for i = 0; i < allowed.length(); i = i + 1 {
    let k = allowed[i]
    let v = self.get_str(obj, k)
    if v.is_undefined() {
      continue
    }
    let tmp = StringBuilder()
    if ic_is_bool_option(k, n) {
      tmp.write_string(if self.truthy(v) { "true" } else { "false" })
    } else if k == "useGrouping" {
      // ECMA-402 GetBooleanOrStringNumberFormatOption:
      // true -> true; falsy (false, 0, -0, NaN, null, "", 0n) -> false;
      // otherwise ToString(v) (e.g. "always", "auto", "min2", "true", "false").
      if v == val_true {
        tmp.write_string("true")
      } else if !self.truthy(v) {
        tmp.write_string("false")
      } else {
        ic_json_escape(tmp, self.ic_option_text(v))
      }
    } else if ic_is_numeric_option(k) {
      let d = self.to_number(v)
      if !d.is_finite() {
        raise self.range_error("Invalid numeric Intl option '\{k}'")
      }
      if k == "minimumFractionDigits" {
        min_frac = Some(d)
      } else if k == "maximumFractionDigits" {
        max_frac = Some(d)
      }
      tmp.write_string(@num.to_text(d))
    } else {
      let s = self.ic_option_text(v)
      if k == "timeZone" {
        tz_val = Some(s)
      } else if k == "localeMatcher" {
        lm_val = s
      } else if k == "type" {
        type_val = s
      } else if k == "style" {
        style_val = s
      } else if k == "granularity" {
        gran_val = s
      } else if k == "currency" {
        currency_val = s
      }
      ic_json_escape(tmp, s)
    }
    if !first {
      sb.write_char(',')
    }
    first = false
    ic_json_escape(sb, k)
    sb.write_char(':')
    sb.write_string(tmp.to_string())
  }
  sb.write_char('}')
  if lm_val != "" && lm_val != "lookup" && lm_val != "best fit" {
    raise self.range_error("Invalid option localeMatcher")
  }
  if n == 0U {
    if style_val == "currency" && currency_val == "" {
      raise self.type_error("Currency code is required with currency style")
    }
    match (min_frac, max_frac) {
      (Some(lo), Some(hi)) =>
        if lo > hi {
          raise self.range_error(
            "minimumFractionDigits must not exceed maximumFractionDigits",
          )
        }
      _ => ()
    }
  }
  if n == 7U {
    if type_val == "" {
      raise self.type_error("Intl.DisplayNames requires options.type")
    }
    if !ic_in_space_list(
        "language region script currency calendar dateTimeField",
        type_val,
      ) {
      raise self.range_error("Invalid DisplayNames type")
    }
  }
  if n == 6U &&
    gran_val != "" &&
    gran_val != "grapheme" &&
    gran_val != "word" &&
    gran_val != "sentence" {
    raise self.range_error("Invalid granularity")
  }
  if n == 4U {
    if type_val != "" &&
      type_val != "conjunction" &&
      type_val != "disjunction" &&
      type_val != "unit" {
      raise self.range_error("Invalid ListFormat type")
    }
    if style_val != "" &&
      style_val != "long" &&
      style_val != "short" &&
      style_val != "narrow" {
      raise self.range_error("Invalid ListFormat style")
    }
  }
  if n == 1U {
    match tz_val {
      Some(tz_str) => {
        let _ = self.ic_zone_text(tz_str)
      }
      None => ()
    }
  }
  sb.to_string()
}

///|
fn Runtime::ic_array(self : Runtime, items : Array[String]) -> Value raise Throw {
  self.check_array_len(items.length().to_uint64())
  let out = self.new_array([])
  for i = 0; i < items.length(); i = i + 1 {
    self.check_string_len(items[i].length().to_uint64(), true)
    let x = self.str(items[i])
    self.array_push_checked(out, x)
  }
  out
}

///|
fn Runtime::ic_prop(self : Runtime, obj : Value, name : String, v : Value) -> Unit {
  let k = self.key(name)
  self.define_prop(obj, k, v)
}

///|
fn Runtime::ic_set(self : Runtime, obj : Value, name : String, s : String) -> Unit {
  let v = self.str(s)
  self.ic_prop(obj, name, v)
}

///|
fn Runtime::ic_inherits(
  self : Runtime,
  x : Value,
  target : Value,
) -> Bool raise Throw {
  let mut obj = x
  for i = 0; i < 4096; i = i + 1 {
    if !obj.is_object() {
      return false
    }
    if i >= 8 && (i & 7) == 0 {
      self.poll_work(8UL)
    }
    obj = self.proto_of(obj.ix())
    if obj == target {
      return true
    }
  }
  raise self.range_error("Prototype chain limit")
}

// ---------------------------------------------------------------------------
// Main Intl dispatcher
// ---------------------------------------------------------------------------

///|
fn Runtime::ic_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let x = self.arg(a, 0U)
  let y = self.arg(a, 1U)
  let mut this = self.this_val(a)
  let n = id / 100U
  let op = id % 100U
  // Intl.supportedValuesOf
  if id == 1001U {
    return self.ic_supported_values(x)
  }
  // Intl.getCanonicalLocales & Intl.*.supportedLocalesOf
  if id == 1000U || (id < 1000U && op == 1U) {
    let tags = self.ic_locales(x)
    if id == 1000U {
      let payload = StringBuilder()
      payload.write_char('[')
      for i = 0; i < tags.length(); i = i + 1 {
        if i > 0 {
          payload.write_char(',')
        }
        ic_json_escape(payload, tags[i])
      }
      payload.write_char(']')
      match
        self.ic_host_json(
          "Intl.getCanonicalLocales",
          "",
          "{}",
          payload.to_string(),
        ) {
        Some(arr) => return arr
        None => ()
      }
      return self.ic_array(tags)
    }
    if !y.is_undefined() {
      let _ = self.ic_options_json(y, n)
    }
    return self.ic_array(tags)
  }
  // String.prototype.localeCompare
  if id == 1012U {
    if this.is_nullish() {
      raise self.type_error("String required")
    }
    let left = self.to_string(this)
    let right = self.to_string(x)
    let tags = self.ic_locales(y)
    let locale = if tags.length() > 0 { tags[0] } else { "en-US" }
    let opts_json = self.ic_options_json(self.arg(a, 2U), 5U)
    return self.ic_compare_strings(
      "String.localeCompare",
      locale,
      opts_json,
      left,
      right,
    )
  }
  // String.prototype.toLocaleLowerCase / toLocaleUpperCase
  if id == 1010U || id == 1011U {
    if this.is_nullish() {
      raise self.type_error("String receiver required")
    }
    let s = self.to_string(this)
    let tags = self.ic_locales(x)
    let locale = if tags.length() > 0 { tags[0] } else { "" }
    let text = self.to_mbt_string(s)
    let op_name = if id == 1010U {
      "String.toLocaleLowerCase"
    } else {
      "String.toLocaleUpperCase"
    }
    match self.ic_host_str(op_name, locale, "{}", text) {
      Some(v) => return v
      None => ()
    }
    let out = if id == 1010U {
      if locale != "" {
        @unorm.lower_locale(text, locale)
      } else {
        @unorm.lower(text)
      }
    } else if locale != "" {
      @unorm.upper_locale(text, locale)
    } else {
      @unorm.upper(text)
    }
    self.check_string_len(out.length().to_uint64(), true)
    return self.str(out)
  }
  // Date.prototype.toLocaleString / toLocaleDateString / toLocaleTimeString
  if id >= 1031U && id <= 1033U {
    if self.class_of(this) != CLASS_DATE {
      raise self.type_error("Date required")
    }
    let ms = self.hidden(this, 0U).as_num()
    if ms.is_nan() {
      return self.str("Invalid Date")
    }
    let tags = self.ic_locales(x)
    let locale = if tags.length() > 0 { tags[0] } else { "en-US" }
    let opts_json = self.ic_options_json(y, 1U)
    let op_name = match id {
      1031U => "Date.toLocaleString"
      1032U => "Date.toLocaleDateString"
      _ => "Date.toLocaleTimeString"
    }
    let iso = match @date.iso_string(ms) {
      Some(s) => s
      None => return self.str("Invalid Date")
    }
    match self.ic_host_str(op_name, locale, opts_json, iso) {
      Some(v) => return v
      None => ()
    }
    let fallback = match id {
      1031U => @date.to_string(ms, self.date_zone)
      1032U => @date.date_string(ms, self.date_zone)
      _ => @date.time_string(ms, self.date_zone)
    }
    return self.str(fallback)
  }
  // Number.prototype.toLocaleString & BigInt.prototype.toLocaleString
  if id == 1020U || id == 1021U {
    let cls = if id == 1020U { CLASS_NUMBER } else { CLASS_BIGINT }
    let value = if self.class_of(this) == cls {
      self.hidden(this, 0U)
    } else {
      this
    }
    let ok = if id == 1020U { value.is_number() } else { value.is_bigint() }
    if !ok {
      raise self.type_error("Invalid receiver")
    }
    let tags = self.ic_locales(x)
    let locale = if tags.length() > 0 { tags[0] } else { "en-US" }
    let opts_json = self.ic_options_json(y, 0U)
    let fallback_val = if id == 1020U {
      self.number_to_string(value)
    } else {
      self.bigint_to_string(value, 10U)
    }
    let wire_val = if id == 1020U &&
      value.as_num().reinterpret_as_uint64() == 0x8000_0000_0000_0000UL {
      "-0"
    } else {
      self.to_mbt_string(fallback_val)
    }
    let op_name = if id == 1020U {
      "Number.toLocaleString"
    } else {
      "BigInt.toLocaleString"
    }
    match self.ic_host_str(op_name, locale, opts_json, wire_val) {
      Some(v) => return v
      None => return fallback_val
    }
  }
  // Constructors (op == 0)
  if op == 0U {
    if self.new_target.is_undefined() && n != 0U && n != 1U && n != 5U {
      raise self.type_error("Constructor requires new")
    }
    let chain = n <= 1U && self.new_target.is_undefined()
    let proto = self.proto_from_new_target(100U + n)
    if n == 9U {
      return self.ic_make_locale(proto, x, y)
    }
    let tags = self.ic_locales(x)
    let locale = if tags.length() > 0 { tags[0] } else { "en-US" }
    let opts_json = self.ic_options_json(y, n)
    let m = (self.hidden(self.callee(a), 0U).bits & 4095UL).to_uint()
    let obj = self.new_state_object(proto, STATE_INTL + n, [
      self.str(locale),
      self.str(opts_json),
      Value::raw(m.to_uint64()),
      val_undefined,
    ])
    if chain && self.ic_inherits(this, proto) {
      let key : Key = { bits: self.proto(112U).bits }
      if !self.define_own(this.ix(), key, Desc::data(obj, 0U)) {
        raise self.type_error("Cannot initialize formatter")
      }
      return this
    }
    return obj
  }
  // Segments & SegmentIterator methods
  if n == 6U && op >= 10U {
    return self.ic_segments_call(op, this, x)
  }
  // Bound function invocation (op == 7)
  if op == 7U {
    this = self.hidden(self.callee(a), 2U)
  }
  // Legacy chaining unwrap for NumberFormat / DateTimeFormat
  if n <= 1U &&
    (op == 2U || op == 3U) &&
    !self.is_state(this, STATE_INTL + n) &&
    self.ic_inherits(this, self.proto(100U + n)) {
    this = self.get(this, { bits: self.proto(112U).bits })
  }
  if !self.is_state(this, STATE_INTL + n) {
    raise self.type_error("Incompatible Intl receiver")
  }
  if n == 9U {
    return self.ic_locale_call(this, op)
  }
  // Getter for bound `.format` (NumberFormat, DateTimeFormat) and `.compare` (Collator)
  if op == 3U && (n == 0U || n == 1U || n == 5U) {
    let mut bound = self.hidden(this, 4U)
    if bound.is_undefined() {
      let m = self.hidden(this, 3U).ix()
      bound = self.new_native_with(
        m,
        id + 4U,
        "",
        if n == 5U { 2U } else { 1U },
        [this],
      )
      self.set_hidden(this, 4U, bound)
    }
    return bound
  }
  let locale = self.to_mbt_string(self.hidden(this, 1U))
  let opts_json = self.to_mbt_string(self.hidden(this, 2U))
  if op == 2U {
    return self.ic_resolved_options(n, locale, opts_json)
  }
  match n {
    0U => self.ic_format_number(locale, opts_json, x, y, op)
    1U => self.ic_format_date(locale, opts_json, x, y, op)
    2U => self.ic_plural(locale, opts_json, x, y, op == 5U)
    3U => self.ic_relative_time(locale, opts_json, x, y, op == 4U)
    4U => self.ic_list_format(locale, opts_json, x, op == 4U)
    5U => {
      let left = self.to_string(x)
      let right = self.to_string(y)
      self.ic_compare_strings("Collator.compare", locale, opts_json, left, right)
    }
    6U => self.ic_segment(locale, opts_json, x)
    7U => self.ic_display_names(locale, opts_json, x)
    _ => self.ic_duration_format(locale, opts_json, x, op == 4U)
  }
}

// ---------------------------------------------------------------------------
// Intl.supportedValuesOf & resolvedOptions
// ---------------------------------------------------------------------------

///|
fn Runtime::ic_supported_values(
  self : Runtime,
  x : Value,
) -> Value raise Throw {
  let key = self.to_text(x)
  if !ic_in_space_list(
      "calendar collation currency numberingSystem timeZone unit",
      key,
    ) {
    raise self.range_error("Invalid Intl.supportedValuesOf key")
  }
  match self.ic_host_json("Intl.supportedValuesOf", "", "{}", key) {
    Some(v) => return v
    None => ()
  }
  let items : Array[String] = match key {
    "calendar" => {
      let arr : Array[String] = []
      for i = 0; i < tp_cals.length(); i = i + 1 {
        arr.push(tp_cals[i])
      }
      arr.sort_by(ic_str_cmp)
      arr
    }
    "collation" => ["default"]
    "currency" => ["EUR", "GBP", "JPY", "USD"]
    "numberingSystem" => ["latn"]
    "timeZone" => {
      let arr : Array[String] = ["UTC"]
      for h = 1; h <= 12; h = h + 1 {
        arr.push("Etc/GMT+\{h}")
      }
      for h = 1; h <= 14; h = h + 1 {
        arr.push("Etc/GMT-\{h}")
      }
      arr.sort_by(ic_str_cmp)
      arr
    }
    _ =>
      [
        "acre", "bit", "byte", "celsius", "centimeter", "day", "degree", "fahrenheit",
        "fluid-ounce", "foot", "gallon", "gigabit", "gigabyte", "gram", "hectare",
        "hour", "inch", "kilobit", "kilobyte", "kilogram", "kilometer", "liter",
        "megabit", "megabyte", "meter", "microsecond", "mile", "mile-scandinavian",
        "milliliter", "millimeter", "millisecond", "minute", "month", "nanosecond",
        "ounce", "percent", "petabyte", "pound", "second", "stone", "terabit", "terabyte",
        "week", "yard", "year",
      ]
  }
  self.ic_array(items)
}

///|
fn Runtime::ic_resolved_options(
  self : Runtime,
  n : UInt32,
  locale : String,
  opts_json : String,
) -> Value raise Throw {
  let op_name = "\{ic_names[u32i(n)]}.resolvedOptions"
  match self.ic_host_json(op_name, locale, opts_json, "") {
    Some(v) => return v
    None => ()
  }
  let out = self.new_object()
  self.ic_set(out, "locale", ic_base(locale))
  let parsed = try {
    Some(self.json_parse(string_to_wtf8_bytes(opts_json), val_undefined))
  } catch {
    Throw(v) => {
      if self.terminated {
        raise Throw(v)
      }
      None
    }
  }
  match parsed {
    Some(parsed) =>
      if parsed.is_object() {
        let keys = try {
          self.own_keys(parsed.ix())
        } catch {
          _ => []
        }
        for i = 0; i < keys.length(); i = i + 1 {
          let k = keys[i]
          if k.is_symbol() {
            continue
          }
          let v = try {
            self.get(parsed, k)
          } catch {
            _ => val_undefined
          }
          if !v.is_undefined() {
            self.define_prop(out, k, v)
          }
        }
      }
    None => ()
  }
  if n == 0U {
    if !self.has_own_str(out, "numberingSystem") {
      self.ic_set(out, "numberingSystem", "latn")
    }
    if !self.has_own_str(out, "style") {
      self.ic_set(out, "style", "decimal")
    }
  } else if n == 1U {
    if !self.has_own_str(out, "calendar") {
      self.ic_set(out, "calendar", "iso8601")
    }
    if !self.has_own_str(out, "numberingSystem") {
      self.ic_set(out, "numberingSystem", "latn")
    }
    if !self.has_own_str(out, "timeZone") {
      self.ic_set(
        out,
        "timeZone",
        if self.date_zone.name == "" { "UTC" } else { self.date_zone.name },
      )
    }
  } else if n == 2U {
    if !self.has_own_str(out, "type") {
      self.ic_set(out, "type", "cardinal")
    }
    if !self.has_own_str(out, "pluralCategories") {
      self.ic_prop(out, "pluralCategories", self.ic_array(["one", "other"]))
    }
  } else if n == 4U {
    if !self.has_own_str(out, "type") {
      self.ic_set(out, "type", "conjunction")
    }
    if !self.has_own_str(out, "style") {
      self.ic_set(out, "style", "long")
    }
  } else if n == 5U {
    if !self.has_own_str(out, "usage") {
      self.ic_set(out, "usage", "sort")
    }
    if !self.has_own_str(out, "sensitivity") {
      self.ic_set(out, "sensitivity", "variant")
    }
    if !self.has_own_str(out, "numeric") {
      self.ic_prop(out, "numeric", val_false)
    }
  } else if n == 6U {
    if !self.has_own_str(out, "granularity") {
      self.ic_set(out, "granularity", "grapheme")
    }
  }
  out
}

///|
fn Runtime::has_own_str(self : Runtime, o : Value, name : String) -> Bool {
  let k = self.key(name)
  self.ordinary_get_own(o.ix(), k) is Some(_)
}

// ---------------------------------------------------------------------------
// NumberFormat, DateTimeFormat, Collator, PluralRules, RelativeTimeFormat,
// ListFormat, Segmenter, DisplayNames, DurationFormat
// ---------------------------------------------------------------------------

///|
fn ic_is_numeric_text(s : String) -> Bool {
  let n = s.length()
  if n == 0 {
    return false
  }
  let mut i = 0
  while i < n && s.code_unit_at(i).to_int() == 32 {
    i = i + 1
  }
  if i < n && (s.code_unit_at(i).to_int() == 45 || s.code_unit_at(i).to_int() == 43) {
    i = i + 1
  }
  let mut digits = 0
  while i < n {
    let c = s.code_unit_at(i).to_int()
    if c >= 48 && c <= 57 {
      digits = digits + 1
      i = i + 1
    } else {
      break
    }
  }
  if i < n && s.code_unit_at(i).to_int() == 46 {
    i = i + 1
    while i < n {
      let c = s.code_unit_at(i).to_int()
      if c >= 48 && c <= 57 {
        digits = digits + 1
        i = i + 1
      } else {
        break
      }
    }
  }
  while i < n && s.code_unit_at(i).to_int() == 32 {
    i = i + 1
  }
  digits > 0 && i == n
}

///|
fn Runtime::ic_number_text(self : Runtime, x : Value) -> String raise Throw {
  if x.is_string() {
    let raw = self.to_mbt_string(x)
    if ic_is_numeric_text(raw) {
      return raw
    }
  }
  let v = self.to_numeric(x)
  if v.is_bigint() {
    self.to_mbt_string(self.bigint_to_string(v, 10U))
  } else if v.as_num().reinterpret_as_uint64() == 0x8000_0000_0000_0000UL {
    "-0"
  } else {
    self.to_mbt_string(self.number_to_string(v))
  }
}

///|
fn Runtime::ic_make_part(
  self : Runtime,
  kind : String,
  text : String,
  source : String,
) -> Value {
  let obj = self.new_object()
  self.ic_set(obj, "type", kind)
  self.ic_set(obj, "value", text)
  if source != "" {
    self.ic_set(obj, "source", source)
  }
  obj
}

///|
fn Runtime::ic_number_parts_fallback(
  self : Runtime,
  s : String,
  source : String,
) -> Array[Value] {
  let out : Array[Value] = []
  if s == "NaN" {
    out.push(self.ic_make_part("nan", s, source))
    return out
  }
  let mut rest = s
  if rest.has_prefix("-") {
    out.push(self.ic_make_part("minusSign", "-", source))
    rest = rest[1:].to_owned()
  }
  if rest == "Infinity" {
    out.push(self.ic_make_part("infinity", rest, source))
    return out
  }
  match rest.find(".") {
    Some(dot) => {
      out.push(self.ic_make_part("integer", rest[:dot].to_owned(), source))
      out.push(self.ic_make_part("decimal", ".", source))
      out.push(self.ic_make_part("fraction", rest[dot + 1:].to_owned(), source))
    }
    None => out.push(self.ic_make_part("integer", rest, source))
  }
  out
}

///|
fn Runtime::ic_format_number(
  self : Runtime,
  locale : String,
  opts_json : String,
  x : Value,
  y : Value,
  op : UInt32,
) -> Value raise Throw {
  let is_range = op == 5U || op == 6U
  let as_parts = op == 4U || op == 6U
  if is_range {
    if x.is_undefined() || y.is_undefined() {
      raise self.type_error("formatRange requires start and end arguments")
    }
    let a = self.ic_number_text(x)
    let b = self.ic_number_text(y)
    if a == "NaN" || b == "NaN" {
      raise self.range_error("Invalid number in formatRange")
    }
    let op_name = if as_parts {
      "NumberFormat.formatRangeToParts"
    } else {
      "NumberFormat.formatRange"
    }
    let host_res = if as_parts {
      self.ic_host_json(op_name, locale, opts_json, ic_json_pair(a, b))
    } else {
      self.ic_host_str(op_name, locale, opts_json, ic_json_pair(a, b))
    }
    match host_res {
      Some(v) => return v
      None => ()
    }
    if !as_parts {
      return self.str(if a == b { a } else { "\{a} – \{b}" })
    }
    let out = self.new_array([])
    if a == b {
      let ps = self.ic_number_parts_fallback(a, "shared")
      for i = 0; i < ps.length(); i = i + 1 {
        self.array_push_checked(out, ps[i])
      }
      return out
    }
    let pa = self.ic_number_parts_fallback(a, "startRange")
    for i = 0; i < pa.length(); i = i + 1 {
      self.array_push_checked(out, pa[i])
    }
    self.array_push_checked(out, self.ic_make_part("literal", " – ", "shared"))
    let pb = self.ic_number_parts_fallback(b, "endRange")
    for i = 0; i < pb.length(); i = i + 1 {
      self.array_push_checked(out, pb[i])
    }
    return out
  }
  let s = self.ic_number_text(x)
  let op_name = if as_parts {
    "NumberFormat.formatToParts"
  } else {
    "NumberFormat.format"
  }
  let host_res = if as_parts {
    self.ic_host_json(op_name, locale, opts_json, s)
  } else {
    self.ic_host_str(op_name, locale, opts_json, s)
  }
  match host_res {
    Some(v) => return v
    None => ()
  }
  if !as_parts {
    return self.str(s)
  }
  let out = self.new_array([])
  let ps = self.ic_number_parts_fallback(s, "")
  for i = 0; i < ps.length(); i = i + 1 {
    self.array_push_checked(out, ps[i])
  }
  out
}

///|
fn Runtime::ic_date_text(self : Runtime, x : Value) -> String raise Throw {
  if self.is_state(x, TP_STATE + 6U) {
    raise self.type_error("Cannot format Temporal.ZonedDateTime directly")
  }
  for k = 0U; k <= 5U; k = k + 1U {
    if self.is_state(x, TP_STATE + k) {
      return self.tp_format(k, self.tp_load(x), val_undefined)
    }
  }
  let ms = if x.is_undefined() {
    self.now_ms_val
  } else {
    @date.clip(self.to_number(x))
  }
  if !ms.is_finite() {
    raise self.range_error("Invalid time value")
  }
  match @date.iso_string(ms) {
    Some(iso) => iso
    None => raise self.range_error("Invalid time value")
  }
}

///|
fn Runtime::ic_format_date(
  self : Runtime,
  locale : String,
  opts_json : String,
  x : Value,
  y : Value,
  op : UInt32,
) -> Value raise Throw {
  let is_range = op == 5U || op == 6U
  let as_parts = op == 4U || op == 6U
  if is_range {
    if x.is_undefined() || y.is_undefined() {
      raise self.type_error("formatRange requires start and end arguments")
    }
    let a = self.ic_date_text(x)
    let b = self.ic_date_text(y)
    let op_name = if as_parts {
      "DateTimeFormat.formatRangeToParts"
    } else {
      "DateTimeFormat.formatRange"
    }
    let host_res = if as_parts {
      self.ic_host_json(op_name, locale, opts_json, ic_json_pair(a, b))
    } else {
      self.ic_host_str(op_name, locale, opts_json, ic_json_pair(a, b))
    }
    match host_res {
      Some(v) => return v
      None => ()
    }
    if !as_parts {
      return self.str(if a == b { a } else { "\{a} – \{b}" })
    }
    let out = self.new_array([])
    if a == b {
      self.array_push_checked(out, self.ic_make_part("literal", a, "shared"))
      return out
    }
    self.array_push_checked(out, self.ic_make_part("literal", a, "startRange"))
    self.array_push_checked(out, self.ic_make_part("literal", " – ", "shared"))
    self.array_push_checked(out, self.ic_make_part("literal", b, "endRange"))
    return out
  }
  let s = self.ic_date_text(x)
  let op_name = if as_parts {
    "DateTimeFormat.formatToParts"
  } else {
    "DateTimeFormat.format"
  }
  let host_res = if as_parts {
    self.ic_host_json(op_name, locale, opts_json, s)
  } else {
    self.ic_host_str(op_name, locale, opts_json, s)
  }
  match host_res {
    Some(v) => return v
    None => ()
  }
  if !as_parts {
    return self.str(s)
  }
  let out = self.new_array([])
  self.array_push_checked(out, self.ic_make_part("literal", s, ""))
  out
}

///|
fn Runtime::ic_compare_strings(
  self : Runtime,
  op_name : String,
  locale : String,
  opts_json : String,
  left : Value,
  right : Value,
) -> Value raise Throw {
  let ls = self.str_len(left).to_uint64()
  let rs = self.str_len(right).to_uint64()
  self.poll_work(16UL + (ls + rs) / 8UL)
  let payload = ic_json_pair(self.to_mbt_string(left), self.to_mbt_string(right))
  match self.call_host_intl(op_name, locale, opts_json, payload) {
    IntlResult::Ok(res) => {
      let bytes = string_to_wtf8_bytes(res)
      let n = @num.from_text(Bytes::from_array(bytes))
      if !n.is_nan() {
        return Value::num(n)
      }
    }
    IntlResult::Unsupported | IntlResult::Undefined | IntlResult::Err(_) => ()
  }
  let l_nfc = @unorm.nfc(self.to_mbt_string(left))
  let r_nfc = @unorm.nfc(self.to_mbt_string(right))
  if l_nfc == r_nfc {
    return Value::int(0)
  }
  let l_val = self.str(l_nfc)
  let r_val = self.str(r_nfc)
  Value::int(self.str_cmp(l_val, r_val))
}

///|
fn Runtime::ic_plural(
  self : Runtime,
  locale : String,
  opts_json : String,
  x : Value,
  y : Value,
  is_range : Bool,
) -> Value raise Throw {
  let a = self.to_number(x)
  if is_range {
    if x.is_undefined() || y.is_undefined() {
      raise self.type_error("selectRange requires start and end")
    }
    let b = self.to_number(y)
    if a.is_nan() || b.is_nan() {
      raise self.range_error("Invalid number in selectRange")
    }
    match
      self.ic_host_str(
        "PluralRules.selectRange",
        locale,
        opts_json,
        ic_json_pair(@num.to_text(a), @num.to_text(b)),
      ) {
      Some(v) => return v
      None => ()
    }
    return self.str(if b == 1.0 { "one" } else { "other" })
  }
  match
    self.ic_host_str(
      "PluralRules.select",
      locale,
      opts_json,
      @num.to_text(a),
    ) {
    Some(v) => return v
    None => ()
  }
  let ordinal = opts_json.contains("\"ordinal\"")
  let cat = if ordinal {
    let n = a.abs().trunc().to_int64()
    let mod10 = n % 10L
    let mod100 = n % 100L
    if mod10 == 1L && mod100 != 11L {
      "one"
    } else if mod10 == 2L && mod100 != 12L {
      "two"
    } else if mod10 == 3L && mod100 != 13L {
      "few"
    } else {
      "other"
    }
  } else if a == 1.0 {
    "one"
  } else {
    "other"
  }
  self.str(cat)
}

///|
fn ic_singular_rel_unit(unit : String) -> String? {
  match unit {
    "year" | "years" => Some("year")
    "quarter" | "quarters" => Some("quarter")
    "month" | "months" => Some("month")
    "week" | "weeks" => Some("week")
    "day" | "days" => Some("day")
    "hour" | "hours" => Some("hour")
    "minute" | "minutes" => Some("minute")
    "second" | "seconds" => Some("second")
    _ => None
  }
}

///|
fn Runtime::ic_relative_time(
  self : Runtime,
  locale : String,
  opts_json : String,
  x : Value,
  y : Value,
  as_parts : Bool,
) -> Value raise Throw {
  let n = self.to_number(x)
  if !n.is_finite() {
    raise self.range_error("Value must be finite")
  }
  let raw_unit = self.to_text(y)
  let unit = match ic_singular_rel_unit(raw_unit) {
    Some(u) => u
    None => raise self.range_error("Invalid relative time unit: \{raw_unit}")
  }
  let op_name = if as_parts {
    "RelativeTimeFormat.formatToParts"
  } else {
    "RelativeTimeFormat.format"
  }
  let host_res = if as_parts {
    self.ic_host_json(
      op_name,
      locale,
      opts_json,
      ic_json_pair(@num.to_text(n), unit),
    )
  } else {
    self.ic_host_str(
      op_name,
      locale,
      opts_json,
      ic_json_pair(@num.to_text(n), unit),
    )
  }
  match host_res {
    Some(v) => return v
    None => ()
  }
  let neg = n < 0.0 ||
    (n == 0.0 && n.reinterpret_as_uint64() == 0x8000_0000_0000_0000UL)
  let mag = n.abs()
  let mag_s = @num.to_text(mag)
  let plural = if mag == 1.0 { unit } else { "\{unit}s" }
  if !as_parts {
    return self.str(
      if neg { "\{mag_s} \{plural} ago" } else { "in \{mag_s} \{plural}" },
    )
  }
  let out = self.new_array([])
  if !neg {
    self.array_push_checked(out, self.ic_make_part("literal", "in ", ""))
  }
  let np = self.new_object()
  self.ic_set(np, "type", "integer")
  self.ic_set(np, "value", mag_s)
  self.ic_set(np, "unit", unit)
  self.array_push_checked(out, np)
  self.array_push_checked(
    out,
    self.ic_make_part(
      "literal",
      if neg { " \{plural} ago" } else { " \{plural}" },
      "",
    ),
  )
  out
}

///|
fn Runtime::ic_list_format(
  self : Runtime,
  locale : String,
  opts_json : String,
  x : Value,
  as_parts : Bool,
) -> Value raise Throw {
  let items : Array[Value] = []
  let mut size = 0UL
  if !x.is_undefined() {
    let iter = self.iterate(x)
    while true {
      match self.step(iter) {
        None => break
        Some(v) => {
          if !v.is_string() || items.length() >= 100000 {
            let _ = try {
              self.close_iter(iter)
            } catch {
              _ => ()
            }
            raise self.type_error("Invalid string list")
          }
          size = size + self.str_len(v).to_uint64()
          if size > 16000000UL {
            let _ = try {
              self.close_iter(iter)
            } catch {
              _ => ()
            }
            raise self.range_error("List too large")
          }
          items.push(v)
        }
      }
    }
  }
  let max_str = self.max_allowed_string_len()
  let max_payload_units = {
    let h = self.heap_limit / 2UL
    let m = if h < max_str { h } else { max_str }
    if m < 16_000_000UL { m } else { 16_000_000UL }
  }
  let sb = StringBuilder()
  sb.write_char('[')
  let mut payload_units = 2UL // '[' and ']'
  let mut work_acc = 0UL
  for i = 0; i < items.length(); i = i + 1 {
    if i > 0 {
      payload_units = payload_units + 1UL
    }
    let item_s = self.to_mbt_string(items[i])
    let slen = item_s.length()
    // Pre-compute escaped UTF-16 length and charge work BEFORE appending so
    // control-character 6x expansion never allocates past heap_limit.
    let mut esc_units = 2UL // surrounding quotes
    for k = 0; k < slen; k = k + 1 {
      let u = item_s.code_unit_at(k).to_int()
      esc_units = esc_units +
        (
          if u == 34 || u == 92 || u == 8 || u == 12 || u == 10 || u == 13 || u == 9 {
            2UL
          } else if u < 32 {
            6UL
          } else {
            1UL
          }
        )
    }
    work_acc = work_acc + 1UL + slen.to_uint64() / 8UL
    if work_acc >= 64UL {
      self.poll_work(work_acc)
      work_acc = 0UL
    }
    if payload_units + esc_units > max_payload_units {
      if work_acc > 0UL {
        self.poll_work(work_acc)
      }
      raise self.range_error("List too large")
    }
    payload_units = payload_units + esc_units
    if i > 0 {
      sb.write_char(',')
    }
    ic_json_escape(sb, item_s)
  }
  if work_acc > 0UL {
    self.poll_work(work_acc)
  }
  sb.write_char(']')
  let payload = sb.to_string()
  let op_name = if as_parts {
    "ListFormat.formatToParts"
  } else {
    "ListFormat.format"
  }
  let host_res = if as_parts {
    self.ic_host_json(op_name, locale, opts_json, payload)
  } else {
    self.ic_host_str(op_name, locale, opts_json, payload)
  }
  match host_res {
    Some(v) => return v
    None => ()
  }
  let is_disj = opts_json.contains("\"disjunction\"")
  let is_unit = opts_json.contains("\"unit\"")
  let parts = if as_parts { self.new_array([]) } else { val_undefined }
  let buf = StrBuf::new()
  let len = items.length()
  let mut out_len = 0UL
  for i = 0; i < len; i = i + 1 {
    if i > 0 {
      let sep = if is_unit {
        ", "
      } else if len == 2 {
        if is_disj { " or " } else { " and " }
      } else if i + 1 == len {
        if is_disj { ", or " } else { ", and " }
      } else {
        ", "
      }
      out_len = out_len + sep.length().to_uint64()
      if parts.is_undefined() && out_len > max_str {
        raise self.range_error("Invalid string length")
      }
      let sv = self.str(sep)
      if parts.is_undefined() {
        buf.push_value(self, sv)
      } else {
        let obj = self.new_object()
        self.ic_set(obj, "type", "literal")
        self.ic_prop(obj, "value", sv)
        self.array_push_checked(parts, obj)
      }
    }
    out_len = out_len + self.str_len(items[i]).to_uint64()
    if parts.is_undefined() {
      self.check_string_len(out_len, true)
      buf.push_value(self, items[i])
    } else {
      let obj = self.new_object()
      self.ic_set(obj, "type", "element")
      self.ic_prop(obj, "value", items[i])
      self.array_push_checked(parts, obj)
    }
  }
  if as_parts {
    parts
  } else {
    self.check_string_len(out_len, true)
    self.build_str(buf)
  }
}

///|
fn Runtime::ic_display_names(
  self : Runtime,
  locale : String,
  opts_json : String,
  x : Value,
) -> Value raise Throw {
  let code = self.to_text(x)
  match self.ic_host_str("DisplayNames.of", locale, opts_json, code) {
    Some(v) => return v
    None => ()
  }
  if opts_json.contains("\"none\"") {
    val_undefined
  } else {
    self.str(code)
  }
}

///|
fn Runtime::ic_duration_format(
  self : Runtime,
  locale : String,
  opts_json : String,
  x : Value,
  as_parts : Bool,
) -> Value raise Throw {
  let d = self.tp_duration(x)
  let sb = StringBuilder()
  sb.write_char('{')
  let mut first = true
  for i = 0; i < 10; i = i + 1 {
    if d.parts[i] != 0.0 {
      if !first {
        sb.write_char(',')
      }
      first = false
      ic_json_escape(sb, tp_units[i])
      sb.write_char(':')
      sb.write_string(@num.to_text(d.parts[i]))
    }
  }
  if first {
    // ECMA-402 Intl.DurationFormat rejects an empty duration object `{}`; emit
    // an explicit zero field when all 10 components are zero.
    sb.write_string("\"seconds\":0")
  }
  sb.write_char('}')
  let op_name = if as_parts {
    "DurationFormat.formatToParts"
  } else {
    "DurationFormat.format"
  }
  let host_res = if as_parts {
    self.ic_host_json(op_name, locale, opts_json, sb.to_string())
  } else {
    self.ic_host_str(op_name, locale, opts_json, sb.to_string())
  }
  match host_res {
    Some(v) => return v
    None => ()
  }
  let labels : ReadOnlyArray[String] = [
    "yr", "mth", "wk", "day", "hr", "min", "sec", "ms", "μs", "ns",
  ]
  if !as_parts {
    let out = StringBuilder()
    let mut written = false
    for i = 0; i < 10; i = i + 1 {
      if d.parts[i] != 0.0 {
        if written {
          out.write_string(", ")
        }
        written = true
        out.write_string("\{@num.to_text(d.parts[i])} \{labels[i]}")
      }
    }
    return self.str(out.to_string())
  }
  let arr = self.new_array([])
  let mut written = false
  for i = 0; i < 10; i = i + 1 {
    if d.parts[i] != 0.0 {
      if written {
        self.array_push_checked(arr, self.ic_make_part("literal", ", ", ""))
      }
      written = true
      let p = self.new_object()
      self.ic_set(p, "type", "integer")
      self.ic_set(p, "value", @num.to_text(d.parts[i]))
      self.ic_set(p, "unit", tp_units[i][:tp_units[i].length() - 1].to_owned())
      self.array_push_checked(arr, p)
      self.array_push_checked(arr, self.ic_make_part("literal", " ", ""))
      self.array_push_checked(arr, self.ic_make_part("unit", labels[i], ""))
    }
  }
  arr
}

// ---------------------------------------------------------------------------
// Intl.Segmenter & Segments / Iterator
// ---------------------------------------------------------------------------

///|
fn Runtime::ic_segment(
  self : Runtime,
  locale : String,
  opts_json : String,
  x : Value,
) -> Value raise Throw {
  let input = self.to_string(x)
  let len = self.str_len(input)
  if len > 1000000U {
    raise self.range_error("Input too long")
  }
  let is_word = opts_json.contains("\"word\"")
  let is_sentence = opts_json.contains("\"sentence\"")
  let index = self.new_array([])
  // Check if host provided boundary indices JSON array `[[end, isWordLike], ...]`
  match
    self.ic_host_json(
      "Segmenter.segment",
      locale,
      opts_json,
      self.to_mbt_string(input),
    ) {
    Some(arr) =>
      if self.is_array(arr) {
        let n = self.array_len(arr.ix())
        self.check_array_len(n.to_uint64())
        for i = 0U; i < n; i = i + 1U {
          if i > 0U && (i & 255U) == 0U {
            self.poll_work(64UL)
          }
          let item = self.get(arr, Key::index(i))
          let packed = if self.is_array(item) {
            let end_off = self.get(item, Key::index(0U)).as_num().to_uint64()
            let word_flag = if self.truthy(self.get(item, Key::index(1U))) {
              1UL
            } else {
              0UL
            }
            end_off * 2UL + word_flag
          } else {
            item.as_num().to_uint64()
          }
          self.array_push_checked(index, Value::uint(packed))
        }
        let rem_h = n.to_uint64() & 255UL
        if rem_h >= 16UL {
          self.poll_work(rem_h / 4UL)
        }
        return self.new_state_object(
          self.proto(110U),
          STATE_INTL + 10U,
          [input, index, Value::bool(is_word)],
        )
      }
    None => ()
  }
  // Clean fallback boundary splitter (UTF-16 surrogate-aware)
  let c = self.chars(input)
  let mut i = 0U
  let mut steps = 0UL
  while i < c.len {
    if is_word {
      let cp = self.ic_code_point_at(c, i)
      let word_like = @unorm.is_letter_or_number(cp)
      let mut j = i + (if cp >= 0x10000U { 2U } else { 1U })
      steps = steps + 1UL
      if (steps & 255UL) == 0UL {
        self.poll_work(64UL)
      }
      if word_like {
        while j < c.len {
          let next_cp = self.ic_code_point_at(c, j)
          steps = steps + 1UL
          if (steps & 255UL) == 0UL {
            self.poll_work(64UL)
          }
          if !@unorm.is_letter_or_number(next_cp) {
            break
          }
          j = j + (if next_cp >= 0x10000U { 2U } else { 1U })
        }
      }
      self.array_push_checked(
        index,
        Value::uint(j.to_uint64() * 2UL + (if word_like { 1UL } else { 0UL })),
      )
      i = j
    } else if is_sentence {
      let mut j = i
      while j < c.len {
        let u = self.unit(c, j)
        j = j + 1U
        steps = steps + 1UL
        if (steps & 255UL) == 0UL {
          self.poll_work(64UL)
        }
        if u == 46U || u == 33U || u == 63U || u == 10U {
          while j < c.len && self.unit(c, j) == 32U {
            j = j + 1U
            steps = steps + 1UL
            if (steps & 255UL) == 0UL {
              self.poll_work(64UL)
            }
          }
          break
        }
      }
      self.array_push_checked(index, Value::uint(j.to_uint64() * 2UL))
      i = j
    } else {
      let cp = self.ic_code_point_at(c, i)
      let step = if cp >= 0x10000U { 2U } else { 1U }
      i = i + step
      steps = steps + 1UL
      if (steps & 255UL) == 0UL {
        self.poll_work(64UL)
      }
      self.array_push_checked(index, Value::uint(i.to_uint64() * 2UL))
    }
  }
  let rem_s = steps & 255UL
  if rem_s >= 16UL {
    self.poll_work(rem_s / 4UL)
  }
  self.new_state_object(self.proto(110U), STATE_INTL + 10U, [
    input,
    index,
    Value::bool(is_word),
  ])
}

///|
fn Runtime::ic_code_point_at(self : Runtime, c : Chars, i : UInt32) -> UInt32 {
  let u = self.unit(c, i)
  if u >= 0xD800U && u < 0xDC00U && i + 1U < c.len {
    let lo = self.unit(c, i + 1U)
    if lo >= 0xDC00U && lo < 0xE000U {
      return 0x10000U + ((u - 0xD800U) << 10) + (lo - 0xDC00U)
    }
  }
  u
}

///|
fn Runtime::ic_boundary(
  self : Runtime,
  index : Value,
  i : UInt32,
) -> UInt32 raise Throw {
  self.get(index, Key::index(i)).as_num().to_uint()
}

///|
fn Runtime::ic_segment_record(
  self : Runtime,
  obj : Value,
  i : UInt32,
) -> Value raise Throw {
  let input = self.hidden(obj, 1U)
  let index = self.hidden(obj, 2U)
  let start = if i == 0U { 0U } else { self.ic_boundary(index, i - 1U) / 2U }
  let end = self.ic_boundary(index, i)
  let result = self.new_object()
  let segment = self.substring(input, start, end / 2U)
  self.ic_prop(result, "segment", segment)
  self.ic_prop(result, "index", Value::uint(start.to_uint64()))
  self.ic_prop(result, "input", input)
  if self.hidden(obj, 3U) == val_true {
    self.ic_prop(result, "isWordLike", Value::bool(end % 2U != 0U))
  }
  result
}

///|
fn Runtime::ic_segments_call(
  self : Runtime,
  op : UInt32,
  this : Value,
  x : Value,
) -> Value raise Throw {
  if op == 12U {
    if !self.is_state(this, STATE_INTL + 11U) {
      raise self.type_error("Invalid segment iterator")
    }
    let obj = self.hidden(this, 1U)
    let i = self.hidden(this, 2U).ix()
    if obj.is_undefined() || i >= self.array_len(self.hidden(obj, 2U).ix()) {
      self.set_hidden(this, 1U, val_undefined)
      return self.iter_result(val_undefined, true)
    }
    self.set_hidden(this, 2U, Value::raw(i.to_uint64() + 1UL))
    let v = self.ic_segment_record(obj, i)
    return self.iter_result(v, false)
  }
  if !self.is_state(this, STATE_INTL + 10U) {
    raise self.type_error("Invalid Segments object")
  }
  if op == 11U {
    return self.new_state_object(self.proto(111U), STATE_INTL + 11U, [
      this,
      Value::raw(0UL),
    ])
  }
  let at = self.to_integer(x)
  if at < 0.0 || at >= self.str_len(self.hidden(this, 1U)).to_double() {
    return val_undefined
  }
  let index = self.hidden(this, 2U)
  let mut lo = 0U
  let mut hi = self.array_len(index.ix())
  while lo < hi {
    let m = (lo + hi) / 2U
    if self.ic_boundary(index, m) / 2U <= at.to_uint() {
      lo = m + 1U
    } else {
      hi = m
    }
  }
  if lo >= self.array_len(index.ix()) {
    return val_undefined
  }
  self.ic_segment_record(this, lo)
}

// ---------------------------------------------------------------------------
// Intl.Locale
// ---------------------------------------------------------------------------

///|
let ic_locale_opt_seq : ReadOnlyArray[Int] = [0, 2, 3, 4, 1, 5, 6]

///|
fn Runtime::ic_make_locale(
  self : Runtime,
  proto : Value,
  x : Value,
  o : Value,
) -> Value raise Throw {
  let input = self.ic_tag(x)
  if o.is_null() {
    raise self.type_error("Invalid options")
  }
  let name = ic_base(input)
  let fields = ic_subtags(name)
  if !o.is_undefined() {
    let obj = if o.is_object() { o } else { self.to_object(o) }
    for i = 0; i < 3; i = i + 1 {
      let v = self.get_str(obj, ic_locale_keys[i])
      if !v.is_undefined() {
        let s = self.to_text(v)
        let valid = match i {
          0 =>
            ic_ascii_letters(s) &&
            s.length() >= 2 &&
            s.length() != 4 &&
            s.length() <= 8
          1 => ic_ascii_letters(s) && s.length() == 4
          _ => ic_region(s)
        }
        if !valid {
          raise self.range_error("Invalid locale subtag")
        }
        fields[i] = s
      }
    }
    let variants = self.get_str(obj, "variants")
    if !variants.is_undefined() {
      let s = self.to_text(variants)
      if s == "" || ic_canon("en-\{s}") == "" {
        raise self.range_error("Invalid variants")
      }
      let vparts = ic_split_char(s, 45)
      for j = 0; j < vparts.length(); j = j + 1 {
        let vp = vparts[j]
        let c0 = if vp.length() > 0 { vp.code_unit_at(0).to_int() } else { 0 }
        if vp.length() < 5 && !(vp.length() == 4 && c0 >= 48 && c0 <= 57) {
          raise self.range_error("Invalid variant")
        }
      }
      fields[3] = s
    }
    let ext_sb = StringBuilder()
    for si = 0; si < ic_locale_opt_seq.length(); si = si + 1 {
      let i = ic_locale_opt_seq[si]
      let v = self.get_str(obj, ic_locale_keys[i + 4])
      if v.is_undefined() {
        continue
      }
      let mut s = if i == 5 {
        if self.truthy(v) { "true" } else { "false" }
      } else {
        self.to_text(v)
      }
      if i == 3 && ic_in_space_list("0 1 2 3 4 5 6 7", s) {
        let n = match ic_parse_uint(s) {
          Some(k) => k
          None => 0
        }
        s = ic_days[(n + 6) % 7]
      }
      if !ic_type_valid(s) ||
        (i == 1 && !ic_in_space_list("upper lower false", s)) ||
        (i == 4 && !ic_in_space_list("h11 h12 h23 h24", s)) {
        raise self.range_error("Invalid Locale option")
      }
      ext_sb.write_string("-\{ic_locale_ext[i]}-\{s}")
    }
    let mut_ext = ext_sb.to_string()
    let mut tail = input[name.length():].to_owned()
    if mut_ext != "" {
      let pos = match tail.find("-u-") {
        Some(idx) => idx
        None => tail.length()
      }
      let priv_pos = match tail.find("-x-") {
        Some(idx) => idx
        None => tail.length()
      }
      if pos < priv_pos {
        tail = "\{tail[:pos].to_owned()}-u\{mut_ext}\{tail[pos + 2:].to_owned()}"
      } else {
        tail = "\{tail[:priv_pos].to_owned()}-u\{mut_ext}\{tail[priv_pos:].to_owned()}"
      }
    }
    let tag = ic_canon(ic_write_tag(fields, tail))
    if tag == "" {
      raise self.range_error("Invalid Locale")
    }
    return self.new_state_object(proto, STATE_INTL + 9U, [self.str(tag)])
  }
  self.new_state_object(proto, STATE_INTL + 9U, [self.str(input)])
}

///|
fn Runtime::ic_locale_call(
  self : Runtime,
  this : Value,
  op : UInt32,
) -> Value raise Throw {
  let value = self.hidden(this, 1U)
  if op == 10U {
    return value
  }
  let tag = self.to_mbt_string(value)
  let name = ic_base(tag)
  let parts = ic_subtags(name)
  if op >= 20U && op <= 31U {
    let key = u32i(op - 20U)
    let s = match key {
      0 | 1 | 2 => parts[key]
      3 => name
      11 => parts[3]
      _ => ic_ext(tag, ic_locale_ext[key - 4])
    }
    if key == 9 {
      return Value::bool(s == "true")
    }
    if s == "true" && key >= 4 && key <= 10 {
      return empty_string
    }
    if s == "" {
      return val_undefined
    }
    return self.str(s)
  }
  if op == 11U || op == 12U {
    let op_name = if op == 11U { "Locale.maximize" } else { "Locale.minimize" }
    let next_tag = match self.call_host_intl(op_name, tag, "{}", "") {
      IntlResult::Ok(res) => if res != "" { res } else { tag }
      IntlResult::Unsupported | IntlResult::Undefined | IntlResult::Err(_) => tag
    }
    return self.new_state_object(self.proto(109U), STATE_INTL + 9U, [
      self.str(next_tag),
    ])
  }
  if op == 44U {
    if parts[2] == "" {
      return val_undefined
    }
    return self.ic_array(["UTC"])
  }
  if op == 45U {
    let result = self.new_object()
    let rtl = parts[1] == "Arab" ||
      parts[1] == "Hebr" ||
      (parts[1] == "" && ic_in_space_list("ar he fa ur ps dv", parts[0]))
    self.ic_set(result, "direction", if rtl { "rtl" } else { "ltr" })
    return result
  }
  if op == 46U {
    let result = self.new_object()
    let mut first = 1UL
    let fw = ic_ext(tag, "fw")
    for i = 0; i < 7; i = i + 1 {
      if fw == ic_days[i] {
        first = (i + 1).to_uint64()
      }
    }
    self.ic_prop(result, "firstDay", Value::uint(first))
    let weekend = self.new_array([Value::int(6), Value::int(7)])
    self.ic_prop(result, "weekend", weekend)
    return result
  }
  let ext_key = match op {
    40U => "ca"
    41U => "co"
    42U => "hc"
    _ => "nu"
  }
  let ext = ic_ext(tag, ext_key)
  if ext != "" {
    return self.ic_array([if ext == "true" { "" } else { ext }])
  }
  let def_val = match op {
    40U => "gregory"
    41U => "default"
    42U => "h23"
    _ => "latn"
  }
  self.ic_array([def_val])
}
