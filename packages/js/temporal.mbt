// Temporal ISO core: Instant, PlainDate, PlainTime, PlainDateTime, PlainYearMonth,
// PlainMonthDay, ZonedDateTime, Duration, Now, and Date.prototype.toTemporalInstant.
// Ported from .upstream/blood-browser/pkg/engine/js/temporal.blood.

///|
const TP_PROTO : UInt32 = 80U

///|
const TP_STATE : UInt32 = 300U

///|
let tp_names : ReadOnlyArray[String] = [
  "Instant", "PlainDate", "PlainTime", "PlainDateTime", "PlainYearMonth", "PlainMonthDay",
  "ZonedDateTime", "Duration", "Now",
]

///|
const TP_DAY : Int64 = 86400000000000L

///|
const TP_SEC : Int64 = 1000000000L

///|
let tp_clock : ReadOnlyArray[String] = [
  "hour", "minute", "second", "millisecond", "microsecond", "nanosecond",
]

///|
let tp_units : ReadOnlyArray[String] = [
  "years", "months", "weeks", "days", "hours", "minutes", "seconds", "milliseconds",
  "microseconds", "nanoseconds",
]

///|
let tp_scale : ReadOnlyArray[Int64] = [
  0L, 0L, 604800000000000L, 86400000000000L, 3600000000000L, 60000000000L, 1000000000L,
  1000000L, 1000L, 1L,
]

///|
/// A date/time is two exact integers: day and nanosecond within the day.
/// Immutable value record (update with `{ ..t, ... }` to avoid aliasing).
priv struct TpTime {
  day : Int64
  ns : Int64
  zone : Value
  cal : UInt32
}

///|
fn TpTime::zero() -> TpTime {
  { day: 0L, ns: 0L, zone: val_undefined, cal: 0U }
}

///|
fn Runtime::install_temporal(self : Runtime) -> Unit {
  let m = self.add_mod({ f: tp_dispatch })
  let ns = self.new_state_object(self.proto(P_OBJECT), TP_STATE + 8U, [
    Value::uint(m.to_uint64()),
    Value::uint(self.realm.to_uint64()),
  ])
  self.set_tag(ns, "Temporal")
  self.define_global("Temporal", ns)
  self.set_intrinsic(TP_PROTO + 8U, ns)
  self.heap[u32i(ns.ix())] = self.heap[u32i(ns.ix())] | HF_LAZY
  self.install(self.proto(P_DATE), m, [def_method("toTemporalInstant", 899U)])
}

///|
fn Runtime::tp_init_if_temporal(self : Runtime, f : Value) -> Unit {
  if self.is_state(f, TP_STATE + 8U) {
    self.tp_init(f)
  }
}

///|
fn Runtime::tp_def(
  self : Runtime,
  target : Value,
  m : UInt32,
  name : String,
  id : UInt32,
  len : UInt32,
) -> Unit {
  let key = self.key(name)
  let f = self.new_native(m, id, name, len)
  self.define_flags(target, key, f, HIDDEN)
}

///|
fn Runtime::tp_getter(
  self : Runtime,
  target : Value,
  m : UInt32,
  name : String,
  id : UInt32,
) -> Unit {
  let key = self.key(name)
  let f = self.new_native(m, id, "get \{name}", 0U)
  let _ = self.ordinary_define(
    target.ix(),
    key,
    Desc::accessor(f, val_undefined, CONFIGURABLE),
  )
}

///|
let tp_ctor_lengths : ReadOnlyArray[UInt32] = [1U, 3U, 0U, 3U, 2U, 2U, 2U, 0U]

///|
let tp_now_methods : ReadOnlyArray[String] = [
  "instant", "plainDateISO", "plainTimeISO", "plainDateTimeISO", "zonedDateTimeISO",
  "timeZoneId",
]

///|
let tp_proto_methods : ReadOnlyArray[String] = [
  "toString", "toJSON", "toLocaleString", "valueOf", "equals", "add", "subtract",
  "until", "since", "round", "with", "withCalendar", "withPlainTime", "withTimeZone",
  "toPlainDate", "toPlainTime", "toPlainDateTime", "toPlainYearMonth", "toPlainMonthDay",
  "toZonedDateTime", "toZonedDateTimeISO",
]

///|
let tp_calendar_fields : ReadOnlyArray[String] = [
  "calendarId", "monthCode", "day", "year", "month", "era", "eraYear", "daysInMonth",
  "daysInYear", "monthsInYear", "inLeapYear", "dayOfWeek", "dayOfYear", "weekOfYear",
  "yearOfWeek",
]

///|
fn Runtime::tp_init(self : Runtime, ns : Value) -> Unit {
  let saved_realm = self.realm
  self.realm = self.hidden(ns, 2U).ix()
  let m = self.hidden(ns, 1U).ix()
  for k = 0U; k < 9U; k = k + 1U {
    let ki = u32i(k)
    let name = tp_names[ki]
    let code = k * 100U
    let p = self.new_object()
    let key = self.key(name)
    self.set_tag(p, "Temporal.\{name}")
    if k == 8U {
      self.define_flags(ns, key, p, HIDDEN)
      for i = 0U; i < 6U; i = i + 1U {
        self.tp_def(p, m, tp_now_methods[u32i(i)], code + i, 0U)
      }
      continue
    }
    self.set_intrinsic(TP_PROTO + k, p)
    let f = self.new_ctor(m, code, name, tp_ctor_lengths[ki], p)
    self.define_flags(ns, key, f, HIDDEN)
    self.tp_def(f, m, "from", code + 1U, 1U)
    if k != 5U {
      self.tp_def(f, m, "compare", code + 2U, 2U)
    }
    if k == 0U {
      self.tp_def(f, m, "fromEpochMilliseconds", 3U, 1U)
      self.tp_def(f, m, "fromEpochNanoseconds", 4U, 1U)
    }
    for i = 0U; i < 21U; i = i + 1U {
      let yes = match i {
        4U => k != 7U
        5U | 6U => k != 5U
        7U | 8U => k != 5U && k != 7U
        9U => k != 1U && k != 4U && k != 5U
        10U => k != 0U
        11U => k == 1U || k == 3U || k == 6U
        12U => k == 3U || k == 6U
        13U => k == 6U
        14U => k >= 3U && k <= 6U
        15U => k == 3U || k == 6U
        16U => k == 1U || k == 6U
        17U | 18U => k == 1U
        19U => k == 1U || k == 3U
        20U => k == 0U
        _ => true
      }
      if yes {
        let arity : UInt32 = if i < 4U ||
          i == 12U ||
          i == 15U ||
          i == 16U ||
          i == 17U ||
          i == 18U ||
          (i == 14U && k != 4U && k != 5U) {
          0U
        } else {
          1U
        }
        self.tp_def(p, m, tp_proto_methods[u32i(i)], code + 5U + i, arity)
      }
    }
    if k == 6U {
      self.tp_def(p, m, "toInstant", code + 26U, 0U)
      self.tp_def(p, m, "startOfDay", code + 27U, 0U)
      self.tp_def(p, m, "getTimeZoneTransition", code + 28U, 1U)
      self.tp_getter(p, m, "timeZoneId", code + 29U)
      self.tp_getter(p, m, "offset", code + 30U)
      self.tp_getter(p, m, "offsetNanoseconds", code + 31U)
      self.tp_getter(p, m, "hoursInDay", code + 32U)
    }
    if k == 0U || k == 6U {
      self.tp_getter(p, m, "epochMilliseconds", code + 33U)
      self.tp_getter(p, m, "epochNanoseconds", code + 34U)
    }
    if k == 7U {
      self.tp_def(p, m, "abs", code + 35U, 0U)
      self.tp_def(p, m, "negated", code + 36U, 0U)
      self.tp_def(p, m, "total", code + 37U, 1U)
      self.tp_getter(p, m, "sign", code + 38U)
      self.tp_getter(p, m, "blank", code + 39U)
      for i = 0U; i < 10U; i = i + 1U {
        self.tp_getter(p, m, tp_units[u32i(i)], code + 40U + i)
      }
    }
    if k == 2U || k == 3U || k == 6U {
      for i = 0U; i < 6U; i = i + 1U {
        self.tp_getter(p, m, tp_clock[u32i(i)], code + 50U + i)
      }
    }
    if k == 1U || (k >= 3U && k <= 6U) {
      for i = 0U; i < 15U; i = i + 1U {
        if (k == 5U && i > 2U) || (k == 4U && (i == 2U || i > 10U)) {
          continue
        }
        self.tp_getter(p, m, tp_calendar_fields[u32i(i)], code + 60U + i)
      }
      if k != 4U && k != 5U {
        self.tp_getter(p, m, "daysInWeek", code + 75U)
      }
    }
  }
  self.realm = saved_realm
}

///|
fn tp_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let v = try {
    rt.tp_call(id / 100U, id % 100U, { base, argc })
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
fn tp_balance(t : TpTime) -> TpTime {
  let ns = (t.ns % TP_DAY + TP_DAY) % TP_DAY
  { ..t, day: t.day + (t.ns - ns) / TP_DAY, ns }
}

///|
fn tp_ms(t : TpTime) -> Int64 {
  t.day * 86400000L + t.ns / 1000000L
}

///|
fn tp_epoch(t : TpTime) -> @bigint.BigInt {
  @num.big_from_i64(t.day) * @num.big_from_i64(TP_DAY) +
  @num.big_from_i64(t.ns)
}

///|
fn big_to_i64(x : @bigint.BigInt) -> Int64 {
  if x < 0N {
    0L - (-x).to_uint64().reinterpret_as_int64()
  } else {
    x.to_uint64().reinterpret_as_int64()
  }
}

///|
fn Runtime::tp_to_big(self : Runtime, v : Value) -> Value raise Throw {
  let x = self.to_primitive(v, Number)
  if x.is_bigint() {
    return x
  }
  if x.is_bool() {
    return if x == val_true {
      self.new_bigint(false, [1UL])
    } else {
      self.new_bigint(false, [])
    }
  }
  if x.is_string() {
    let b = self.to_utf8_bytes(x)
    match self.parse_big_text(b) {
      Some(n) => return self.store_big(n)
      None => raise self.syntax_error("Invalid BigInt")
    }
  }
  raise self.type_error("Cannot convert to BigInt")
}

///|
fn Runtime::tp_from_big(self : Runtime, x : Value) -> TpTime raise Throw {
  let b = self.tp_to_big(x)
  let n = self.runtime_big(b)
  if n.abs().bit_length() > 73 {
    raise self.range_error("Instant out of range")
  }
  let denom = @num.big_from_i64(TP_DAY)
  let q0 = n / denom
  let q1 = n % denom
  let t = tp_balance({
    day: big_to_i64(q0),
    ns: big_to_i64(q1),
    zone: val_undefined,
    cal: 0U,
  })
  self.tp_valid(t, 0U)
}

///|
fn Runtime::tp_from_ms(self : Runtime, x : Double) -> TpTime raise Throw {
  if !(x.abs() <= @date.limit) || x.trunc() != x {
    raise self.range_error("Invalid epoch milliseconds")
  }
  let xi = x.to_int64()
  tp_balance({
    day: xi / 86400000L,
    ns: xi % 86400000L * 1000000L,
    zone: val_undefined,
    cal: 0U,
  })
}

///|
fn Runtime::tp_valid(
  self : Runtime,
  t : TpTime,
  k : UInt32,
) -> TpTime raise Throw {
  if k == 2U {
    return { day: 0L, ns: t.ns, zone: val_undefined, cal: 0U }
  }
  let instant = k == 0U || k == 6U
  let min = if instant {
    -100000000L
  } else if k == 4U {
    -100000019L
  } else {
    -100000001L
  }
  let max = if k == 4U { 100000017L } else { 100000000L }
  if t.day < min ||
    t.day > max ||
    (instant && t.day == max && t.ns != 0L) ||
    (k == 3U && t.day == min && t.ns == 0L) {
    raise self.range_error("Temporal value outside supported range")
  }
  {
    day: t.day,
    ns: if k == 1U || k == 4U || k == 5U { 0L } else { t.ns },
    zone: if k == 6U { t.zone } else { val_undefined },
    cal: if k == 0U { 0U } else { t.cal },
  }
}

///|
fn Runtime::tp_store(
  self : Runtime,
  k : UInt32,
  t : TpTime,
  construct : Bool,
) -> Value raise Throw {
  let u = self.tp_valid(t, k)
  let proto = if construct {
    self.proto_from_new_target(TP_PROTO + k)
  } else {
    self.proto(TP_PROTO + k)
  }
  self.new_state_object(proto, TP_STATE + k, [
    Value::int(u.day.to_int()),
    Value::uint(u.ns.reinterpret_as_uint64()),
    u.zone,
    Value::uint(u.cal.to_uint64()),
  ])
}

///|
fn Runtime::tp_load(self : Runtime, v : Value) -> TpTime {
  {
    day: self.hidden(v, 1U).as_int().to_int64(),
    ns: self.hidden(v, 2U).as_num().to_int64(),
    zone: self.hidden(v, 3U),
    cal: self.hidden(v, 4U).ix(),
  }
}

///|
fn Runtime::tp_offset(self : Runtime, t : TpTime) -> Int64 {
  if !t.zone.is_string() {
    return 0L
  }
  let name = self.to_mbt_string(t.zone)
  if name == self.date_zone.name {
    return self.date_zone
      .offset_at((tp_ms(t).to_double() / 1000.0).floor().to_int64())
      .to_int64() *
      TP_SEC
  }
  ic_offset(ic_zone_id(name), tp_ms(t)).to_int64() * 60L * TP_SEC
}

///|
fn Runtime::tp_wall(self : Runtime, t : TpTime) -> TpTime {
  tp_balance({ ..t, ns: t.ns + self.tp_offset(t) })
}

///|
fn Runtime::tp_local(self : Runtime, wall : TpTime) -> TpTime {
  let before = self.tp_offset({ ..wall, day: wall.day - 1L })
  let a = tp_balance({ ..wall, ns: wall.ns - before })
  let offset = self.tp_offset(a)
  if before == offset {
    return a
  }
  let b = tp_balance({ ..wall, ns: wall.ns - offset })
  if self.tp_offset(b) == offset {
    b
  } else {
    a
  }
}

///|
fn Runtime::tp_start_of_day(
  self : Runtime,
  wall : TpTime,
) -> TpTime raise Throw {
  let midnight = { ..wall, ns: 0L }
  let before = self.tp_offset({ ..midnight, day: midnight.day - 1L })
  let a = tp_balance({ ..midnight, ns: 0L - before })
  let off_a = self.tp_offset(a)
  let instant = if before == off_a {
    a
  } else {
    let b = tp_balance({ ..midnight, ns: 0L - off_a })
    if self.tp_offset(b) == off_a {
      b
    } else if before < off_a {
      // Midnight falls in a forward DST gap (e.g. America/Toronto 1919-03-31).
      // Binary-search the exact transition instant (first valid instant of the date).
      let mut lo = tp_ms(b)
      let mut hi = tp_ms(a)
      while hi - lo > 1L {
        let mid = lo + (hi - lo) / 2L
        let mid_t = tp_balance({
          ..midnight,
          day: mid / 86400000L,
          ns: mid % 86400000L * 1000000L,
        })
        if self.tp_offset(mid_t) == before {
          lo = mid
        } else {
          hi = mid
        }
      }
      tp_balance({
        ..midnight,
        day: hi / 86400000L,
        ns: hi % 86400000L * 1000000L,
      })
    } else {
      a
    }
  }
  self.tp_valid(instant, 6U)
}

///|
fn Runtime::tp_zone(self : Runtime, x : Value) -> Value raise Throw {
  if self.is_state(x, TP_STATE + 6U) {
    return self.hidden(x, 3U)
  }
  if !x.is_string() {
    raise self.type_error("Expected a time zone string")
  }
  if self.str_len(x) > 4096U {
    raise self.range_error("Invalid time zone")
  }
  let text = self.to_mbt_string(x)
  let mut id = x
  let c0 = if text.length() > 0 { text.code_unit_at(0).to_int() } else { 0 }
  if text.contains("[") || (text.length() > 8 && c0 >= 48 && c0 <= 57) {
    let mut parsed = tp_parse(text, 0U)
    if parsed is None {
      parsed = tp_parse(text, 6U)
    }
    let s = match parsed {
      Some(p) => p
      None => raise self.range_error("Invalid time zone")
    }
    if s.zone != "" {
      id = self.str(s.zone)
    } else if s.z {
      id = self.str("UTC")
    } else if s.subminute {
      raise self.range_error("Invalid offset")
    } else {
      match s.offset {
        Some(off) =>
          id = self.str(ic_offset_name((off / 60000000000L).to_int(), true))
        None => ()
      }
    }
  }
  let o = self.new_object()
  let key = self.key("timeZone")
  self.define_prop(o, key, id)
  let name = self.ic_zone(o)
  self.str(name)
}

///|
fn Runtime::tp_call(
  self : Runtime,
  k : UInt32,
  op : UInt32,
  a : Args,
) -> Value raise Throw {
  let v = self.this_val(a)
  let x = self.arg(a, 0U)
  let y = self.arg(a, 1U)
  if k == 8U {
    if op == 99U {
      if self.class_of(v) != CLASS_DATE {
        raise self.type_error("Expected a Date")
      }
      let ns = self.proto(TP_PROTO + 8U)
      self.unlazy(ns.ix())
      let t = self.tp_from_ms(self.hidden(v, 0U).as_num())
      return self.tp_store(0U, t, false)
    }
    if op == 5U {
      return self.str(self.date_zone.name)
    }
    let mut t = self.tp_from_ms(self.date_now().floor())
    if op != 0U {
      let zone = if x.is_undefined() {
        self.str(self.date_zone.name)
      } else {
        self.tp_zone(x)
      }
      t = { ..t, zone }
      if op != 4U {
        t = self.tp_wall(t)
      }
    }
    return self.tp_store(if op == 4U { 6U } else { op }, t, false)
  }
  if op == 0U && self.new_target.is_undefined() {
    raise self.type_error("Temporal constructor requires new")
  }
  if op >= 5U && !self.is_state(v, TP_STATE + k) {
    raise self.type_error("Incompatible Temporal receiver")
  }
  if op == 8U {
    raise self.type_error("Temporal objects have no primitive numeric value")
  }
  if op == 7U && k <= 6U {
    return self.tp_locale_string(k, v, x, y)
  }
  if k == 7U {
    return self.tp_duration_call(op, a)
  }
  if op < 5U {
    let t = match op {
      0U => self.tp_ctor(k, a)
      3U => self.tp_from_ms(self.to_number(x))
      4U => self.tp_from_big(x)
      _ =>
        self.tp_read(k, x, if op == 1U && k != 0U { y } else { val_undefined })
    }
    if op == 2U {
      let other = self.tp_read(k, y, val_undefined)
      return Value::int(tp_cmp(t, other))
    }
    return self.tp_store(k, t, op == 0U)
  }
  let t = self.tp_load(v)
  if op == 33U {
    return Value::num(tp_ms(t).to_double())
  }
  if op == 34U {
    return self.store_big(tp_epoch(t))
  }
  if op == 29U {
    return t.zone
  }
  let wall = self.tp_wall(t)
  if op >= 50U {
    return self.tp_field(wall, op)
  }
  if op <= 7U {
    let text = self.tp_format(k, t, if op == 5U { x } else { val_undefined })
    return self.str(text)
  }
  if op == 9U {
    let other = self.tp_read(k, x, val_undefined)
    return Value::bool(
      tp_cmp(t, other) == 0 &&
      t.cal == other.cal &&
      (k != 6U || self.str_eq(t.zone, other.zone)),
    )
  }
  if op >= 10U && op <= 14U {
    return self.tp_math(k, op, t, x, y)
  }
  if op == 15U {
    let result = self.tp_fields(k, x, y, Some(t))
    return self.tp_store(k, result, false)
  }
  if op == 16U {
    if x.is_undefined() {
      raise self.type_error("Expected a calendar")
    }
    let cal = self.tp_calendar(x)
    return self.tp_store(k, { ..t, cal }, false)
  }
  if op == 27U {
    return self.tp_store(6U, self.tp_start_of_day(wall), false)
  }
  if op == 17U {
    let ns = if x.is_undefined() {
      0L
    } else {
      self.tp_read(2U, x, val_undefined).ns
    }
    let z = { ..wall, ns }
    return self.tp_store(k, self.tp_local(z), false)
  }
  if op == 18U || op == 25U {
    let z = self.tp_zone(x)
    return self.tp_store(6U, { ..t, zone: z }, false)
  }
  if op == 19U || op == 20U || op == 21U {
    let mut u = wall
    if op == 19U && (k == 4U || k == 5U) {
      if !x.is_object() {
        raise self.type_error("Expected a date field")
      }
      let date = tp_date(t.cal, t.day)
      let f = TpFields::empty()
      f.code = tp_year_code(date.year, date.m)
      f.d = date.d
      if k == 4U {
        let field = self.get_str(x, "day")
        if field.is_undefined() {
          raise self.type_error("Missing day")
        }
        f.d = self.tp_number(field)
        if f.d < 1L {
          raise self.range_error("Invalid day")
        }
        f.y = Some(date.year.y)
      } else {
        if tp_has_era(t.cal) {
          self.tp_read_era(x, f)
        }
        let year = self.get_str(x, "year")
        if !year.is_undefined() {
          f.y = Some(self.tp_number(year))
        }
      }
      u = { ..u, day: self.tp_resolve_date(t.cal, 1U, f, true) }
    }
    if op == 21U && k == 1U && !x.is_undefined() {
      u = { ..u, ns: self.tp_read(2U, x, val_undefined).ns }
    }
    return self.tp_store(op - 18U, u, false)
  }
  if op == 22U || op == 23U {
    let d = tp_date(t.cal, t.day)
    let day = if op == 22U {
      t.day - d.d + 1L
    } else {
      self.tp_reference(t.cal, tp_year_code(d.year, d.m), d.d, true)
    }
    return self.tp_store(
      op - 18U,
      { day, ns: 0L, zone: val_undefined, cal: t.cal },
      false,
    )
  }
  if op == 24U {
    let mut zone = x
    let mut ns = t.ns
    if k == 1U && x.is_object() && !self.is_state(x, TP_STATE + 6U) {
      zone = self.get_str(x, "timeZone")
      let time = self.get_str(x, "plainTime")
      if !time.is_undefined() {
        ns = self.tp_read(2U, time, val_undefined).ns
      }
    }
    let name = self.tp_zone(zone)
    let dis = if k == 3U { self.tp_disambiguation(y) } else { "compatible" }
    let z = self.tp_resolve(
      { day: t.day, ns, zone: name, cal: t.cal },
      None,
      "ignore",
      dis,
    )
    return self.tp_store(6U, z, false)
  }
  if op == 26U {
    return self.tp_store(0U, t, false)
  }
  if op == 28U {
    return self.tp_transition(t, x)
  }
  let offset = self.tp_offset(t)
  if op == 30U {
    return self.str(ic_offset_name((offset / (TP_SEC * 60L)).to_int(), true))
  }
  if op == 31U {
    return Value::num(offset.to_double())
  }
  let start = self.tp_start_of_day(wall)
  let end = self.tp_start_of_day({ ..wall, day: wall.day + 1L })
  Value::num((tp_ms(end) - tp_ms(start)).to_double() / 3600000.0)
}

///|
fn tp_cmp(a : TpTime, b : TpTime) -> Int {
  if a.day < b.day || (a.day == b.day && a.ns < b.ns) {
    -1
  } else if a.day == b.day && a.ns == b.ns {
    0
  } else {
    1
  }
}

///|
fn tp_weekday(day : Int64) -> Int64 {
  (day % 7L + 10L) % 7L + 1L
}

///|
fn Runtime::tp_field(self : Runtime, t : TpTime, op : UInt32) -> Value {
  if op < 56U {
    let divisor = tp_scale[u32i(op - 46U)]
    let mod_base = if op == 50U {
      24L
    } else if op <= 52U {
      60L
    } else {
      1000L
    }
    return Value::int((t.ns / divisor % mod_base).to_int())
  }
  if op == 60U {
    return self.str(tp_cals[u32i(t.cal)])
  }
  let d = tp_date(t.cal, t.day)
  let year = d.year
  match op {
    61U => {
      let code = tp_year_code(year, d.m)
      if code < 0L {
        self.str("M\{tp_pad(0L - code, 2)}L")
      } else {
        self.str("M\{tp_pad(code, 2)}")
      }
    }
    62U => Value::int(d.d.to_int())
    63U => Value::int(year.y.to_int())
    64U => Value::int(d.m.to_int())
    65U | 66U => {
      if !tp_has_era(t.cal) {
        return val_undefined
      }
      let era = tp_era(d)
      if op == 65U {
        self.str(era.0)
      } else {
        Value::int(era.1.to_int())
      }
    }
    67U => Value::int(tp_year_length(year, d.m).to_int())
    68U => Value::int(year.days.to_int())
    69U => Value::int(year.count.to_int())
    70U =>
      Value::bool(
        year.days == 366L ||
        (year.days == 355L && t.cal >= TP_CAL_CIVIL) ||
        year.leap != 0L,
      )
    71U => Value::int(tp_weekday(t.day).to_int())
    72U => Value::int((t.day - year.first + 1L).to_int())
    75U => Value::int(7)
    _ => {
      if t.cal != 0U {
        return val_undefined
      }
      let thursday = t.day + 4L - tp_weekday(t.day)
      let (wyear, _, _) = @date.civil_from_days(thursday)
      if op == 74U {
        Value::int(wyear)
      } else {
        Value::int(((thursday - tp_day(wyear.to_int64(), 1L, 1L)) / 7L + 1L).to_int())
      }
    }
  }
}

///|
fn tp_pad(n : Int64, width : Int) -> String {
  let digits = n.to_string()
  if digits.length() >= width {
    return digits
  }
  let sb = StringBuilder(capacity=width)
  for _i = digits.length(); _i < width; _i = _i + 1 {
    sb.write_char('0')
  }
  sb.write_string(digits)
  sb.to_string()
}

///|
fn tp_fraction(ns : Int64, count : Int64) -> String {
  if count == 0L {
    return ""
  }
  let digits = tp_pad(ns % TP_SEC, 9)
  let mut n = 9
  if count < 0L {
    while n != 0 && digits.code_unit_at(n - 1).to_int() == 48 {
      n = n - 1
    }
  } else {
    let ci = count.to_int()
    n = if ci < 9 { ci } else { 9 }
  }
  if n == 0 {
    ""
  } else {
    ".\{digits[:n].to_owned()}"
  }
}

///|
fn Runtime::tp_precision(self : Runtime, o : Value) -> Int64 raise Throw {
  if o.is_undefined() {
    return -1L
  }
  if !o.is_object() {
    raise self.type_error("Expected options")
  }
  let v = self.get_str(o, "fractionalSecondDigits")
  if v.is_undefined() || (!v.is_number() && self.to_text(v) == "auto") {
    return -1L
  }
  if !v.is_number() || !(v.as_num() >= 0.0 && v.as_num() < 10.0) {
    raise self.range_error("Invalid fractionalSecondDigits")
  }
  v.as_num().to_int64()
}

///|
fn Runtime::tp_rounding_mode(
  self : Runtime,
  opts : Value,
  fallback : String,
) -> String raise Throw {
  let mode = self.tp_option(opts, "roundingMode", fallback)
  match mode {
    "ceil"
    | "floor"
    | "expand"
    | "trunc"
    | "halfCeil"
    | "halfFloor"
    | "halfExpand"
    | "halfTrunc"
    | "halfEven" => mode
    _ => raise self.range_error("Invalid roundingMode")
  }
}

///|
fn Runtime::tp_format(
  self : Runtime,
  k : UInt32,
  instant : TpTime,
  opts : Value,
) -> String raise Throw {
  if !opts.is_undefined() && !opts.is_object() {
    raise self.type_error("Expected options")
  }
  let mut t = instant
  let date = k != 0U && k != 2U
  let time = k == 0U || k == 2U || k == 3U || k == 6U
  // Read all options in strict ASCII alphabetical order before any
  // algorithmic or cross-option validation.
  let cal = if date {
    self.tp_option(opts, "calendarName", "auto")
  } else {
    "auto"
  }
  if cal != "never" && cal != "auto" && cal != "always" && cal != "critical" {
    raise self.range_error("Invalid calendarName")
  }
  let mut count = if time { self.tp_precision(opts) } else { -1L }
  let offset_opt = if k == 6U {
    let o = self.tp_option(opts, "offset", "auto")
    if o != "auto" && o != "never" {
      raise self.range_error("Invalid offset option")
    }
    o
  } else {
    "auto"
  }
  let mode = if time { self.tp_rounding_mode(opts, "trunc") } else { "trunc" }
  let small_unit = if time {
    self.tp_unit_opt(opts, "smallestUnit")
  } else {
    None
  }
  if k == 0U && !opts.is_undefined() {
    let zone = self.get_str(opts, "timeZone")
    if !zone.is_undefined() {
      t = { ..t, zone: self.tp_zone(zone) }
    }
  }
  let tz_name = if k == 6U {
    let show = self.tp_option(opts, "timeZoneName", "auto")
    if show != "auto" && show != "never" && show != "critical" {
      raise self.range_error("Invalid timeZoneName")
    }
    show
  } else {
    "auto"
  }
  let show_cal = cal == "always" ||
    cal == "critical" ||
    (cal == "auto" && t.cal != 0U)
  let full_date = show_cal || t.cal != 0U
  if time {
    match small_unit {
      Some(index) => {
        if index < 5U || index == 10U {
          raise self.range_error("Invalid smallestUnit")
        }
        count = if index == 5U {
          -2L
        } else {
          (u32i(index).to_int64() - 6L) * 3L
        }
      }
      None => ()
    }
    let mut step = 1L
    if count == -2L {
      step = tp_scale[5]
    } else if count >= 0L {
      for _i = count; _i < 9L; _i = _i + 1L {
        step = step * 10L
      }
    }
    t = self.tp_round_time(t, step, mode, k)
    if k == 3U {
      t = self.tp_valid(t, 3U)
    }
  }
  let wall = self.tp_wall(t)
  let sb = StringBuilder()
  if k != 2U {
    let (dy, dm, dd) = @date.civil_from_days(wall.day)
    let y = dy.to_int64()
    if k != 5U || full_date {
      if y < 0L {
        sb.write_string("-\{tp_pad(0L - y, 6)}")
      } else if y > 9999L {
        sb.write_string("+\{tp_pad(y, 6)}")
      } else {
        sb.write_string(tp_pad(y, 4))
      }
      sb.write_char('-')
    }
    sb.write_string(tp_pad(dm.to_int64(), 2))
    if k != 4U || full_date {
      sb.write_string("-\{tp_pad(dd.to_int64(), 2)}")
    }
    if time {
      sb.write_char('T')
    }
  }
  if time {
    sb.write_string(
      "\{tp_pad(wall.ns / tp_scale[4], 2)}:\{tp_pad(wall.ns / tp_scale[5] % 60L, 2)}",
    )
    if count != -2L {
      sb.write_string(
        ":\{tp_pad(wall.ns / TP_SEC % 60L, 2)}\{tp_fraction(wall.ns, count)}",
      )
    }
  }
  if k == 0U && !t.zone.is_string() {
    sb.write_char('Z')
  }
  if t.zone.is_string() {
    if offset_opt == "auto" {
      sb.write_string(
        ic_offset_name((self.tp_offset(t) / 60000000000L).to_int(), true),
      )
    }
    if k == 6U && (tz_name == "auto" || tz_name == "critical") {
      sb.write_string(if tz_name == "critical" { "[!" } else { "[" })
      sb.write_string(self.to_mbt_string(t.zone))
      sb.write_char(']')
    }
  }
  if show_cal {
    sb.write_string(if cal == "critical" { "[!u-ca=" } else { "[u-ca=" })
    sb.write_string(tp_cals[u32i(t.cal)])
    sb.write_char(']')
  }
  sb.to_string()
}

///|
fn Runtime::tp_transition(
  self : Runtime,
  t : TpTime,
  arg : Value,
) -> Value raise Throw {
  if !arg.is_string() && !arg.is_object() {
    raise self.type_error("Expected direction string or options object")
  }
  let direction = if arg.is_string() {
    self.to_mbt_string(arg)
  } else {
    self.tp_option(arg, "direction", "")
  }
  if direction != "next" && direction != "previous" {
    raise self.range_error("Invalid direction")
  }
  let sign = if direction == "next" { 1L } else { -1L }
  let base_ms = tp_ms(t) - (if sign < 0L && t.ns % 1000000L == 0L { 1L } else { 0L })
  let zone_name = self.to_mbt_string(t.zone)
  let use_date_zone = zone_name == self.date_zone.name
  let zone = ic_zone_id(zone_name)
  if !use_date_zone && zone < 2000 {
    return val_null
  }
  let current = if use_date_zone {
    self.date_zone
      .offset_at((base_ms.to_double() / 1000.0).floor().to_int64())
      .to_int64()
  } else {
    ic_offset(zone, base_ms).to_int64() * 60L
  }
  let mut lo = 0L
  for i = 1L; i <= 104L; i = i + 1L {
    let mut hi = i * 604800000L
    let probe_ms = base_ms + sign * hi
    let probe_off = if use_date_zone {
      self.date_zone
        .offset_at((probe_ms.to_double() / 1000.0).floor().to_int64())
        .to_int64()
    } else {
      ic_offset(zone, probe_ms).to_int64() * 60L
    }
    if probe_off != current {
      while hi - lo > 1L {
        let mid = (hi + lo) / 2L
        let mid_ms = base_ms + sign * mid
        let mid_off = if use_date_zone {
          self.date_zone
            .offset_at((mid_ms.to_double() / 1000.0).floor().to_int64())
            .to_int64()
        } else {
          ic_offset(zone, mid_ms).to_int64() * 60L
        }
        if mid_off == current {
          lo = mid
        } else {
          hi = mid
        }
      }
      let target_ms = base_ms + (if sign > 0L { hi } else { 0L - lo })
      let u = self.tp_from_ms(target_ms.to_double())
      return self.tp_store(6U, { ..u, zone: t.zone }, false)
    }
    lo = hi
  }
  val_null
}
