// Strict ISO 8601 Temporal string parser, field bags, and timezone disambiguation.
// Ported from .upstream/blood-browser/pkg/engine/js/temporal_parse.blood.

///|
/// Strict ISO scanner. No Date.parse fallback: Temporal rejects invalid
/// dates instead of balancing them, and keeps up to nine fractional digits.
priv struct TpScan {
  b : String
  mut i : Int
}

///|
fn TpScan::new(text : String) -> TpScan {
  { b: text, i: 0 }
}

///|
fn TpScan::peek(self : TpScan) -> Int {
  if self.i < self.b.length() {
    self.b.code_unit_at(self.i).to_int()
  } else {
    0
  }
}

///|
fn TpScan::take(self : TpScan, c : Int) -> Bool {
  if self.peek() != c {
    return false
  }
  self.i = self.i + 1
  true
}

///|
fn TpScan::digits(self : TpScan, n : Int) -> Int64? {
  let mut v = 0L
  for _j = 0; _j < n; _j = _j + 1 {
    let c = self.peek()
    if c < 48 || c > 57 {
      return None
    }
    v = v * 10L + (c - 48).to_int64()
    self.i = self.i + 1
  }
  Some(v)
}

///|
fn TpScan::fraction(self : TpScan) -> Int64? {
  if !self.take(46) && !self.take(44) {
    return Some(0L)
  }
  let mut v = 0L
  let mut scale = 100000000L
  let start = self.i
  while self.peek() >= 48 && self.peek() <= 57 {
    if scale == 0L {
      return None
    }
    v = v + scale * (self.peek() - 48).to_int64()
    self.i = self.i + 1
    scale = scale / 10L
  }
  if self.i == start {
    None
  } else {
    Some(v)
  }
}

///|
fn TpScan::clock(self : TpScan, offset : Bool) -> Int64? {
  let h = match self.digits(2) {
    Some(x) => x
    None => return None
  }
  let mut m = 0L
  let mut sec = 0L
  let mut frac = 0L
  let colon = self.take(58)
  if colon || (self.peek() >= 48 && self.peek() <= 57) {
    m = match self.digits(2) {
      Some(x) => x
      None => return None
    }
    if (colon && self.take(58)) ||
      (!colon && self.peek() >= 48 && self.peek() <= 57) {
      sec = match self.digits(2) {
        Some(x) => x
        None => return None
      }
      frac = match self.fraction() {
        Some(x) => x
        None => return None
      }
    }
  }
  if !offset && sec == 60L {
    sec = 59L
  }
  if h > 23L || m > 59L || sec > 59L {
    return None
  }
  Some(((h * 60L + m) * 60L + sec) * TP_SEC + frac)
}

///|
priv struct TpParsed {
  mut t : TpTime
  mut calendar : String
  mut zone : String
  mut offset : Int64?
  mut z : Bool
  mut subminute : Bool
}

///|
fn tp_ascii_lower(s : String) -> String {
  let sb = StringBuilder(capacity=s.length())
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c >= 65 && c <= 90 {
      sb.write_char((c + 32).unsafe_to_char())
    } else {
      sb.write_char(c.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
fn tp_parse(text : String, k : UInt32) -> TpParsed? {
  let len = text.length()
  if len == 0 || len > 4096 {
    return None
  }
  for i = 0; i < len; i = i + 1 {
    let c = text.code_unit_at(i).to_int()
    if c >= 128 || c == 0 {
      return None
    }
  }
  let s = TpScan::new(text)
  let out : TpParsed = {
    t: TpTime::zero(),
    calendar: "iso8601",
    zone: "",
    offset: None,
    z: false,
    subminute: false,
  }
  let base_len = match text.find("[") {
    Some(idx) => idx
    None => len
  }
  let c8 = if len >= 9 { text.code_unit_at(8).to_int() } else { 0 }
  let time_only = k == 2U &&
    !(base_len >= 10 && text.code_unit_at(4).to_int() == 45) &&
    !(base_len >= 9 && (c8 == 116 || c8 == 84 || c8 == 32)) &&
    !text.has_prefix("+") &&
    !text.has_prefix("-")
  let mut short = false
  if !time_only {
    let mut y = 1972L
    let md = k == 5U &&
      (
        text.has_prefix("--") ||
        (len >= 5 && text.code_unit_at(2).to_int() == 45) ||
        len == 4 ||
        (len > 4 && text.code_unit_at(4).to_int() == 91)
      )
    let mut sep = false
    if md {
      if text.has_prefix("--") {
        s.i = 2
      }
      short = true
    } else {
      let neg = s.take(45)
      let y_digits = if neg || s.take(43) { 6 } else { 4 }
      y = match s.digits(y_digits) {
        Some(v) => v
        None => return None
      }
      if neg {
        if y == 0L {
          return None
        }
        y = 0L - y
      }
      sep = s.take(45)
    }
    let m = match s.digits(2) {
      Some(v) => v
      None => return None
    }
    let mut d = 1L
    if k == 4U && (s.peek() == 0 || s.peek() == 91) {
      short = true
    } else {
      if md {
        let _ = s.take(45)
      } else if sep && !s.take(45) {
        return None
      }
      d = match s.digits(2) {
        Some(v) => v
        None => return None
      }
    }
    if m < 1L || m > 12L || d < 1L || d > tp_days(y, m) {
      return None
    }
    out.t = { ..out.t, day: tp_day(y, m, d) }
  }
  let prefix = s.take(84) || s.take(116) || (!time_only && s.take(32))
  if k == 2U && !prefix && !time_only {
    return None
  }
  if prefix || time_only {
    if short {
      return None
    }
    let clock_ns = match s.clock(false) {
      Some(v) => v
      None => return None
    }
    out.t = { ..out.t, ns: clock_ns }
    if s.take(122) || s.take(90) {
      if k != 0U && k != 6U {
        return None
      }
      out.z = true
      out.offset = Some(0L)
    } else if s.peek() == 43 || s.peek() == 45 {
      let sign = if s.peek() == 45 { -1L } else { 1L }
      s.i = s.i + 1
      let start = s.i
      let off_ns = match s.clock(true) {
        Some(v) => v
        None => return None
      }
      out.offset = Some(sign * off_ns)
      out.subminute = s.i - start > 5
    }
  }
  // Without a T designator an ambiguous short ISO date wins over
  // a time. Check only the part before any bracketed annotations.
  if time_only && !prefix && s.i >= 4 && s.i <= 7 {
    let raw = text[:s.i].to_owned()
    if tp_parse(raw, 4U) is Some(_) || tp_parse(raw, 5U) is Some(_) {
      return None
    }
  }
  let mut annotated = false
  let mut first_critical = false
  let mut calendar = false
  while s.take(91) {
    let critical = s.take(33)
    let from = s.i
    while s.peek() != 0 && s.peek() != 93 {
      s.i = s.i + 1
    }
    if s.i == from || !s.take(93) {
      return None
    }
    let name = text[from:s.i - 1].to_owned()
    if name.has_prefix("u-ca=") {
      if calendar && (critical || first_critical) {
        return None
      }
      if !calendar {
        out.calendar = tp_ascii_lower(name[5:].to_owned())
        if k != 0U && k != 2U {
          let cal_id = match tp_cal_id(out.calendar) {
            Some(cid) => cid
            None => return None
          }
          out.t = { ..out.t, cal: cal_id }
          if short && cal_id != 0U {
            return None
          }
        }
        first_critical = critical
      }
      calendar = true
      annotated = true
    } else if name.contains("=") {
      if critical {
        return None
      }
      let eq = match name.find("=") {
        Some(pos) => pos
        None => 0
      }
      if eq == 0 || eq + 1 == name.length() {
        return None
      }
      for j = 0; j < eq; j = j + 1 {
        let c = name.code_unit_at(j).to_int()
        let ok = c == 95 ||
          (c >= 97 && c <= 122) ||
          (j != 0 && ((c >= 48 && c <= 57) || c == 45))
        if !ok {
          return None
        }
      }
      annotated = true
    } else {
      if annotated || out.zone != "" {
        return None
      }
      if name.has_prefix("+") || name.has_prefix("-") {
        if ic_fixed_zone(name) == 2000 {
          return None
        }
      } else {
        for j = 0; j < name.length(); j = j + 1 {
          let c = name.code_unit_at(j).to_int()
          let prev = if j > 0 { name.code_unit_at(j - 1).to_int() } else { 0 }
          if (j == 0 || prev == 47) && (c == 47 || (c >= 48 && c <= 57)) {
            return None
          }
          let ok = (c >= 97 && c <= 122) ||
            (c >= 65 && c <= 90) ||
            (c >= 48 && c <= 57) ||
            c == 47 ||
            c == 95 ||
            c == 45 ||
            c == 43 ||
            c == 46
          if !ok {
            return None
          }
        }
      }
      out.zone = name
    }
  }
  if s.i != len || (k == 0U && out.offset is None) || (k == 6U && out.zone == "") {
    return None
  }
  Some(out)
}

///|
fn tp_day(y : Int64, m : Int64, d : Int64) -> Int64 {
  @date.make_day(y.to_double(), (m - 1L).to_double(), d.to_double()).to_int64()
}

///|
fn tp_days(y : Int64, m : Int64) -> Int64 {
  @date.days_in_month(y.to_int(), m.to_byte()).to_int64()
}

///|
fn Runtime::tp_number(self : Runtime, x : Value) -> Int64 raise Throw {
  let n = self.to_number(x)
  if !n.is_finite() {
    raise self.range_error("Non-finite Temporal field")
  }
  n.to_int64()
}

///|
fn Runtime::tp_calendar(self : Runtime, v : Value) -> UInt32 raise Throw {
  if v.is_undefined() {
    return 0U
  }
  if !v.is_string() {
    let kinds : ReadOnlyArray[UInt32] = [1U, 3U, 4U, 5U, 6U]
    for i = 0; i < kinds.length(); i = i + 1 {
      if self.is_state(v, TP_STATE + kinds[i]) {
        return self.tp_load(v).cal
      }
    }
    raise self.type_error("Expected a calendar string")
  }
  if self.str_len(v) > 4096U {
    raise self.range_error("Unsupported calendar")
  }
  let name = self.to_mbt_string(v)
  match tp_cal_id(tp_ascii_lower(name)) {
    Some(id) => return id
    None => ()
  }
  let kinds : ReadOnlyArray[UInt32] = [1U, 4U, 5U, 0U, 2U]
  for i = 0; i < kinds.length(); i = i + 1 {
    match tp_parse(name, kinds[i]) {
      Some(parsed) =>
        match tp_cal_id(parsed.calendar) {
          Some(id) => return id
          None => ()
        }
      None => ()
    }
  }
  raise self.range_error("Unsupported calendar")
}

///|
fn Runtime::tp_ctor_calendar(self : Runtime, v : Value) -> UInt32 raise Throw {
  if v.is_undefined() {
    return 0U
  }
  if !v.is_string() {
    raise self.type_error("Expected a calendar string")
  }
  if self.str_len(v) > 4096U {
    raise self.range_error("Unsupported calendar")
  }
  match tp_cal_id(tp_ascii_lower(self.to_mbt_string(v))) {
    Some(id) => id
    None => raise self.range_error("Unsupported calendar")
  }
}

///|
fn Runtime::tp_read_era(
  self : Runtime,
  bag : Value,
  f : TpFields,
) -> Unit raise Throw {
  let era = self.get_str(bag, "era")
  if !era.is_undefined() {
    let v = self.to_primitive(era, String)
    if !v.is_string() {
      raise self.type_error("Expected an era string")
    }
    f.era = Some(self.to_mbt_string(v))
  }
  let year = self.get_str(bag, "eraYear")
  if !year.is_undefined() {
    f.era_year = Some(self.tp_number(year))
  }
}

///|
fn Runtime::tp_option_opt(
  self : Runtime,
  options : Value,
  name : String,
) -> String? raise Throw {
  if options.is_undefined() {
    return None
  }
  if !options.is_object() {
    raise self.type_error("Expected an options object")
  }
  let x = self.get_str(options, name)
  if x.is_undefined() {
    None
  } else {
    Some(self.to_text(x))
  }
}

///|
fn Runtime::tp_option(
  self : Runtime,
  options : Value,
  name : String,
  fallback : String,
) -> String raise Throw {
  match self.tp_option_opt(options, name) {
    Some(s) => s
    None => fallback
  }
}

///|
/// Parse a Temporal unit-valued option: `None` if absent (`undefined`),
/// `Some(10U)` for `"auto"`, `Some(0U..9U)` for recognized units, or throws
/// `RangeError` immediately for unrecognized strings (including `""`).
fn Runtime::tp_unit_opt(
  self : Runtime,
  options : Value,
  name : String,
) -> UInt32? raise Throw {
  match self.tp_option_opt(options, name) {
    None => None
    Some("auto") => Some(10U)
    Some(s) => Some(self.tp_unit(s))
  }
}

///|
fn Runtime::tp_constrain(self : Runtime, opts : Value) -> Bool raise Throw {
  let overflow = self.tp_option(opts, "overflow", "constrain")
  if overflow == "reject" {
    return false
  }
  if overflow != "constrain" {
    raise self.range_error("Invalid overflow")
  }
  true
}

///|
fn Runtime::tp_clock_ns(
  self : Runtime,
  fields : FixedArray[Int64],
  constrain : Bool,
) -> Int64 raise Throw {
  let limits : ReadOnlyArray[Int64] = [23L, 59L, 59L, 999L, 999L, 999L]
  let mut ns = 0L
  for i = 0; i < 6; i = i + 1 {
    let n = tp_i64_clamp(fields[i], 0L, limits[i])
    if !constrain && n != fields[i] {
      raise self.range_error("Invalid time")
    }
    ns = ns + n * tp_scale[i + 4]
  }
  ns
}

///|
fn Runtime::tp_civil(
  self : Runtime,
  y : Int64,
  month : Int64,
  day : Int64,
  constrain : Bool,
) -> Int64 raise Throw {
  if y < -271821L || y > 275760L || month < 1L || day < 1L {
    raise self.range_error("Invalid date")
  }
  let m = tp_i64_min(month, 12L)
  let d = tp_i64_min(day, tp_days(y, m))
  if !constrain && (m != month || d != day) {
    raise self.range_error("Invalid date")
  }
  tp_day(y, m, d)
}

///|
fn Runtime::tp_ctor_zone(self : Runtime, x : Value) -> Value raise Throw {
  if !x.is_string() {
    raise self.type_error("Expected a time zone")
  }
  if self.str_len(x) > 4096U {
    raise self.range_error("Invalid time zone")
  }
  self.str(self.ic_zone_text(self.to_mbt_string(x)))
}

///|
fn Runtime::tp_ctor(self : Runtime, k : UInt32, a : Args) -> TpTime raise Throw {
  if k == 0U || k == 6U {
    let mut t = self.tp_from_big(self.arg(a, 0U))
    if k == 6U {
      let zone = self.tp_ctor_zone(self.arg(a, 1U))
      let cal = self.tp_ctor_calendar(self.arg(a, 2U))
      t = { ..t, zone, cal }
    }
    return t
  }
  let mut t = TpTime::zero()
  let mut y = 1972L
  let mut m = 1L
  let mut d = 1L
  if k != 2U {
    if k != 5U {
      y = self.tp_number(self.arg(a, 0U))
    }
    m = self.tp_number(self.arg(a, if k == 5U { 0U } else { 1U }))
    if k != 4U {
      d = self.tp_number(self.arg(a, if k == 5U { 1U } else { 2U }))
    }
  }
  if k == 2U || k == 3U {
    let fields : FixedArray[Int64] = FixedArray::make(6, 0L)
    let base_arg = if k == 2U { 0U } else { 3U }
    for j = 0U; j < 6U; j = j + 1U {
      let v = self.arg(a, j + base_arg)
      if !v.is_undefined() {
        fields[u32i(j)] = self.tp_number(v)
      }
    }
    t = { ..t, ns: self.tp_clock_ns(fields, false) }
  }
  if k != 2U {
    let cal_arg = self.arg(a, if k == 3U { 9U } else if k == 1U { 3U } else { 2U })
    let cal = self.tp_ctor_calendar(cal_arg)
    if (k == 4U || k == 5U) && !self.arg(a, 3U).is_undefined() {
      let ref_field = self.tp_number(self.arg(a, 3U))
      if k == 4U {
        d = ref_field
      } else {
        y = ref_field
      }
    }
    let day = self.tp_civil(y, m, d, false)
    t = { ..t, day, cal }
  }
  t
}

///|
let tp_field_order : ReadOnlyArray[UInt32] = [
  6U, 12U, 0U, 4U, 3U, 1U, 7U, 8U, 5U, 9U, 2U, 10U, 11U,
]

///|
let tp_date_field_names : ReadOnlyArray[String] = [
  "day", "month", "monthCode", "offset", "timeZone", "year",
]

///|
fn Runtime::tp_fields(
  self : Runtime,
  k : UInt32,
  bag : Value,
  opts : Value,
  initial : TpTime?,
  relative? : Bool = false,
) -> TpTime raise Throw {
  if !bag.is_object() {
    raise self.type_error("Expected Temporal fields")
  }
  let update = initial is Some(_)
  if update {
    for kind = 1U; kind <= 6U; kind = kind + 1U {
      if self.is_state(bag, TP_STATE + kind) {
        raise self.type_error("Expected a partial field bag")
      }
    }
  }
  let v = match initial {
    Some(x) => x
    None => TpTime::zero()
  }
  let wall = self.tp_wall(v)
  let mut cal = v.cal
  let f = TpFields::empty()
  let ns = wall.ns
  let mut any = false
  let mut zone = v.zone
  if k != 2U || update {
    let calendar = self.get_str(bag, "calendar")
    if update &&
      (!calendar.is_undefined() || !self.get_str(bag, "timeZone").is_undefined()) {
      raise self.type_error("Unexpected calendar or time zone")
    }
    if !update {
      cal = self.tp_calendar(calendar)
    }
  }
  let fields : FixedArray[Int64] = FixedArray::make(6, 0L)
  let has_date = k != 2U
  let has_time = k == 2U || k == 3U || k == 6U
  let mut offset : Int64? = None
  // Alphabetical access and immediate primitive conversion are visible
  // through getters and proxies, including in with() and comparisons.
  for idx = 0; idx < tp_field_order.length(); idx = idx + 1 {
    let field = tp_field_order[idx]
    if field == 12U {
      if tp_has_era(cal) {
        self.tp_read_era(bag, f)
        if f.era is Some(_) || f.era_year is Some(_) {
          any = true
        }
      }
      continue
    }
    if field < 6U {
      if !has_time {
        continue
      }
      let fi = u32i(field)
      let x = self.get_str(bag, tp_clock[fi])
      if !x.is_undefined() {
        fields[fi] = self.tp_number(x)
        any = true
      } else {
        let mod_base = if field == 0U {
          24L
        } else if field <= 2U {
          60L
        } else {
          1000L
        }
        fields[fi] = ns / tp_scale[fi + 4] % mod_base
      }
      continue
    }
    if !has_date ||
      (k == 4U && field == 6U) ||
      (field == 9U && k != 6U) ||
      (field == 10U && (k != 6U || update)) {
      continue
    }
    let x = self.get_str(bag, tp_date_field_names[u32i(field - 6U)])
    if x.is_undefined() {
      continue
    }
    any = true
    match field {
      6U => {
        f.d = self.tp_number(x)
        if f.d < 1L {
          raise self.range_error("Invalid day")
        }
      }
      7U => {
        f.m = self.tp_number(x)
        if f.m < 1L {
          raise self.range_error("Invalid month")
        }
      }
      8U | 9U => {
        let value = self.to_primitive(x, String)
        if !value.is_string() {
          raise self.type_error("Expected a string field")
        }
        let text = self.to_mbt_string(value)
        if field == 9U {
          offset = tp_offset_text(text)
          if offset is None {
            raise self.range_error("Invalid offset")
          }
        } else {
          f.code = self.tp_month_code(text)
        }
      }
      10U => zone = self.tp_zone(x)
      _ => f.y = Some(self.tp_number(x))
    }
  }
  if !any {
    raise self.type_error("Missing fields")
  }
  if relative {
    if zone.is_undefined() {
      let day = self.tp_resolve_date(cal, 1U, f, true)
      return self.tp_valid({ day, ns: 0L, zone: val_undefined, cal }, 1U)
    }
    let day = self.tp_resolve_date(cal, 6U, f, true)
    let t : TpTime = { day, ns: self.tp_clock_ns(fields, true), zone, cal }
    return self.tp_valid(self.tp_resolve(t, offset, "reject", "compatible"), 6U)
  }
  let dis = if k == 6U { self.tp_disambiguation(opts) } else { "compatible" }
  let mode = if k == 6U { self.tp_offset_mode(opts, update) } else { "ignore" }
  let constrain = self.tp_constrain(opts)
  if k == 6U && zone.is_undefined() {
    raise self.type_error("Missing time zone")
  }
  if update && has_date {
    let date = tp_date(cal, wall.day)
    if f.y is None && f.era is None && f.era_year is None && k != 5U {
      f.y = Some(date.year.y)
    }
    if f.m == 0L && f.code == 0L {
      f.code = tp_year_code(date.year, date.m)
    }
    if f.d == 0L {
      f.d = date.d
    }
  }
  if k == 6U && update && offset is None {
    offset = Some(self.tp_offset(v))
  }
  let day = if has_date {
    self.tp_resolve_date(cal, k, f, constrain)
  } else {
    0L
  }
  let t : TpTime = { day, ns: self.tp_clock_ns(fields, constrain), zone, cal }
  if k == 6U {
    self.tp_resolve(t, offset, mode, dis)
  } else {
    t
  }
}

///|
fn Runtime::tp_read(
  self : Runtime,
  k : UInt32,
  x : Value,
  opts : Value,
) -> TpTime raise Throw {
  if self.is_state(x, TP_STATE + k) {
    if k == 6U {
      let _ = self.tp_disambiguation(opts)
      let _ = self.tp_offset_mode(opts, false)
    }
    if k != 0U {
      let _ = self.tp_constrain(opts)
    }
    return self.tp_load(x)
  }
  if (k == 1U || k == 2U || k == 3U) &&
    (
      self.is_state(x, TP_STATE + 6U) ||
      self.is_state(x, TP_STATE + 3U) ||
      (k == 3U && self.is_state(x, TP_STATE + 1U))
    ) {
    let _ = self.tp_constrain(opts)
    let wall = self.tp_wall(self.tp_load(x))
    return self.tp_valid(wall, k)
  }
  if k == 0U && self.is_state(x, TP_STATE + 6U) {
    return { ..self.tp_load(x), zone: val_undefined }
  }
  if x.is_object() && k != 0U {
    return self.tp_valid(self.tp_fields(k, x, opts, None), k)
  }
  if !x.is_string() && !(k == 0U && x.is_object()) {
    raise self.type_error("Expected an ISO string or object")
  }
  let text = self.to_text(x)
  let parsed = match tp_parse(text, k) {
    Some(p) => p
    None => raise self.range_error("Invalid Temporal string")
  }
  let mut t = parsed.t
  if k == 4U || k == 5U {
    if k == 5U && t.cal != 0U {
      let _ = self.tp_valid(t, 1U)
    }
    let date = tp_date(t.cal, t.day)
    let day = if k == 4U {
      t.day - date.d + 1L
    } else {
      self.tp_reference(t.cal, tp_year_code(date.year, date.m), date.d, true)
    }
    t = { ..t, day }
  }
  let dis = if k == 6U { self.tp_disambiguation(opts) } else { "compatible" }
  let mode = if k == 6U { self.tp_offset_mode(opts, false) } else { "use" }
  if k != 0U {
    let _ = self.tp_constrain(opts)
  }
  if k == 6U {
    let z = self.str(parsed.zone)
    t = { ..t, zone: self.tp_zone(z) }
  }
  if k == 0U || k == 6U {
    t = self.tp_resolve(t, parsed.offset, if parsed.z { "use" } else { mode }, dis)
  }
  self.tp_valid(t, k)
}

///|
fn tp_offset_text(text : String) -> Int64? {
  for i = 0; i < text.length(); i = i + 1 {
    let c = text.code_unit_at(i).to_int()
    if c >= 128 || c == 0 {
      return None
    }
  }
  let s = TpScan::new(text)
  let neg = s.take(45)
  if !neg && !s.take(43) {
    return None
  }
  let ns = match s.clock(true) {
    Some(v) => v
    None => return None
  }
  if s.i != text.length() {
    return None
  }
  Some(if neg { 0L - ns } else { ns })
}

///|
fn Runtime::tp_disambiguation(
  self : Runtime,
  opts : Value,
) -> String raise Throw {
  let mode = self.tp_option(opts, "disambiguation", "compatible")
  if mode != "compatible" &&
    mode != "earlier" &&
    mode != "later" &&
    mode != "reject" {
    raise self.range_error("Invalid disambiguation")
  }
  mode
}

///|
fn Runtime::tp_offset_mode(
  self : Runtime,
  opts : Value,
  update : Bool,
) -> String raise Throw {
  let mode = self.tp_option(
    opts,
    "offset",
    if update { "prefer" } else { "reject" },
  )
  if mode != "prefer" &&
    mode != "reject" &&
    mode != "use" &&
    mode != "ignore" {
    raise self.range_error("Invalid offset option")
  }
  mode
}

///|
/// Two offsets bracketing the local time give the possible instants.
/// During a fold both are valid; in a gap neither is valid.
fn Runtime::tp_resolve(
  self : Runtime,
  wall : TpTime,
  offset : Int64?,
  mode : String,
  disambiguation : String,
) -> TpTime raise Throw {
  if mode != "ignore" {
    match offset {
      Some(off) => {
        if mode != "use" && (wall.day < -100000000L || wall.day > 100000000L) {
          raise self.range_error("Wall-clock date outside supported range")
        }
        let candidate = tp_balance({ ..wall, ns: wall.ns - off })
        if mode == "use" || self.tp_offset(candidate) == off {
          return candidate
        }
        if mode == "reject" {
          raise self.range_error("Time zone offset mismatch")
        }
      }
      None => ()
    }
  }
  let before = self.tp_offset({ ..wall, day: wall.day - 1L })
  let after = self.tp_offset({ ..wall, day: wall.day + 1L })
  let a = tp_balance({ ..wall, ns: wall.ns - before })
  if before == after {
    return a
  }
  let b = tp_balance({ ..wall, ns: wall.ns - after })
  let valid_a = self.tp_offset(a) == before
  let valid_b = self.tp_offset(b) == after
  if valid_a != valid_b {
    return if valid_a { a } else { b }
  }
  if disambiguation == "reject" {
    raise self.range_error("Ambiguous or skipped wall time")
  }
  if disambiguation == "compatible" ||
    (disambiguation == "earlier") == (before > after) {
    a
  } else {
    b
  }
}

///|
fn Runtime::tp_month_code(self : Runtime, text : String) -> Int64 raise Throw {
  for i = 0; i < text.length(); i = i + 1 {
    if text.code_unit_at(i).to_int() >= 128 {
      raise self.range_error("Invalid monthCode")
    }
  }
  let scan = TpScan::new(text)
  if !scan.take(77) {
    raise self.range_error("Invalid monthCode")
  }
  let n = match scan.digits(2) {
    Some(v) => v
    None => 0L
  }
  let leap = scan.take(76)
  if scan.i != text.length() || (n == 0L && !leap) {
    raise self.range_error("Invalid monthCode")
  }
  if leap {
    if n == 0L { -100L } else { 0L - n }
  } else {
    n
  }
}
