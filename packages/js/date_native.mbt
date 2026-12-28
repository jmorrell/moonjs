// Date constructor, static methods, and Date.prototype methods using the
// capability-clean deterministic clock (`self.now_ms_val`) and `self.date_zone`.
// Ported from .upstream/blood-browser/pkg/engine/js/date_native.blood.

///|
/// Deterministic current epoch time in milliseconds, configurable via `Runtime::set_now_ms`
/// or an explicit opt-in host callback via `Runtime::set_clock`.
fn Runtime::date_now(self : Runtime) -> Double {
  match self.clock_fn {
    Some(f) => f()
    None => self.now_ms_val
  }
}

///|
fn Runtime::install_date(self : Runtime) -> Unit {
  let m = self.add_mod({ f: date_dispatch })
  let p = self.proto(P_DATE)
  let ctor = self.new_ctor(m, 0U, "Date", 7U, p)
  self.define_global("Date", ctor)
  self.install(ctor, m, [
    def_method("now", 1U),
    def_method("parse", 2U, len=1U),
    def_method("UTC", 3U, len=7U),
  ])
  self.install(p, m, [
    def_method("toString", 4U, len=0U),
    def_method("toDateString", 5U, len=0U),
    def_method("toTimeString", 6U, len=0U),
    def_method("toUTCString", 7U, len=0U),
    def_method("toISOString", 8U, len=0U),
    def_method("toLocaleString", 9U, len=0U),
    def_method("toLocaleDateString", 10U, len=0U),
    def_method("toLocaleTimeString", 11U, len=0U),
    def_method("valueOf", 12U, len=0U),
    def_method("getTime", 13U, len=0U),
    def_method("getTimezoneOffset", 14U, len=0U),
    def_method("getYear", 15U, len=0U),
    def_method("toJSON", 16U, len=1U),
    def_method("setTime", 17U, len=1U),
    def_method("setYear", 18U, len=1U),
    def_method("getFullYear", 20U, len=0U),
    def_method("setFullYear", 40U, len=3U),
    def_method("getMonth", 21U, len=0U),
    def_method("setMonth", 41U, len=2U),
    def_method("getDate", 22U, len=0U),
    def_method("setDate", 42U, len=1U),
    def_method("getHours", 23U, len=0U),
    def_method("setHours", 43U, len=4U),
    def_method("getMinutes", 24U, len=0U),
    def_method("setMinutes", 44U, len=3U),
    def_method("getSeconds", 25U, len=0U),
    def_method("setSeconds", 45U, len=2U),
    def_method("getMilliseconds", 26U, len=0U),
    def_method("setMilliseconds", 46U, len=1U),
    def_method("getDay", 27U, len=0U),
    def_method("getUTCFullYear", 30U, len=0U),
    def_method("setUTCFullYear", 50U, len=3U),
    def_method("getUTCMonth", 31U, len=0U),
    def_method("setUTCMonth", 51U, len=2U),
    def_method("getUTCDate", 32U, len=0U),
    def_method("setUTCDate", 52U, len=1U),
    def_method("getUTCHours", 33U, len=0U),
    def_method("setUTCHours", 53U, len=4U),
    def_method("getUTCMinutes", 34U, len=0U),
    def_method("setUTCMinutes", 54U, len=3U),
    def_method("getUTCSeconds", 35U, len=0U),
    def_method("setUTCSeconds", 55U, len=2U),
    def_method("getUTCMilliseconds", 36U, len=0U),
    def_method("setUTCMilliseconds", 56U, len=1U),
    def_method("getUTCDay", 37U, len=0U),
    def_method("@@toPrimitive", 19U, len=1U, flags=CONFIGURABLE),
  ])
  let utc = try {
    self.get_str(p, "toUTCString")
  } catch {
    _ => val_undefined
  }
  let alias_key = self.key("toGMTString")
  self.define_flags(p, alias_key, utc, HIDDEN)
}

///|
fn date_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let v = try {
    rt.date_call(id, { base, argc })
  } catch {
    Throw(e) => return rt.threw(e)
  }
  rt.ret = v
  true
}

///|
fn date_clamp_u32(v : UInt32, lo : UInt32, hi : UInt32) -> UInt32 {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
fn date_fields(t : Double) -> FixedArray[Double] {
  let p = @date.parts(if t.is_finite() { t.to_int64() } else { 0L })
  [
    p.year.to_double(),
    p.month.to_double(),
    p.day.to_double(),
    p.hour.to_double(),
    p.minute.to_double(),
    p.second.to_double(),
    p.ms.to_double(),
    p.weekday.to_double(),
  ]
}

///|
fn compose_date(
  v : FixedArray[Double],
  is_local : Bool,
  zone : @date.Zone,
) -> Double {
  let t = @date.make_date(
    @date.make_day(v[0], v[1], v[2]),
    @date.make_time(v[3], v[4], v[5], v[6]),
  )
  @date.clip(if is_local { @date.utc(t, zone) } else { t })
}

///|
fn Runtime::date_input(
  self : Runtime,
  a : Args,
  is_local : Bool,
) -> Double raise Throw {
  let arg = self.arg(a, 0U)
  if is_local {
    if a.argc == 0U {
      return self.date_now().floor()
    }
    if a.argc == 1U {
      if self.class_of(arg) == CLASS_DATE {
        return self.hidden(arg, 0U).as_num()
      }
      let v = self.to_primitive(arg, Default)
      if !v.is_string() {
        return @date.clip(self.to_number(v))
      }
      let slen = self.str_len(v).to_uint64()
      if slen >= 64UL {
        self.poll_work(1UL + slen / 8UL)
      }
      let text = self.numeric_bytes(v)
      return @date.parse_in(text, self.date_zone)
    }
  }
  let v = date_fields(0.0)
  let count = date_clamp_u32(a.argc, 1U, 7U)
  for i = 0U; i < count; i = i + 1U {
    v[u32i(i)] = self.to_number(self.arg(a, i))
  }
  v[0] = @date.full_year(v[0])
  compose_date(v, is_local, self.date_zone)
}

///|
fn Runtime::date_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  let arg = self.arg(a, 0U)
  let o = self.this_val(a)
  if id == 0U {
    if self.new_target.is_undefined() {
      let text = @date.to_string(self.date_now().floor(), self.date_zone)
      return self.str(text)
    }
    let t = self.date_input(a, true)
    let p = self.proto_from_new_target(P_DATE)
    let date = self.new_object_with(p, CLASS_DATE, 1U)
    self.set_hidden(date, 0U, Value::num(t))
    return date
  }
  if id == 1U {
    return Value::num(self.date_now().floor())
  }
  if id == 2U {
    let s = self.to_string(arg)
    let slen = self.str_len(s).to_uint64()
    if slen >= 32UL {
      self.poll_work(slen / 8UL)
    }
    let text = self.numeric_bytes(s)
    return Value::num(@date.parse_in(text, self.date_zone))
  }
  if id == 3U {
    return Value::num(self.date_input(a, false))
  }
  if id == 16U {
    let obj = self.to_object(o)
    let prim = self.to_primitive(obj, Number)
    if prim.is_number() && !prim.as_num().is_finite() {
      return val_null
    }
    let k = self.key("toISOString")
    return self.invoke(obj, k, [])
  }
  if id == 19U {
    if !o.is_object() || !arg.is_string() {
      raise self.type_error("Invalid Date conversion")
    }
    let hint = self.to_mbt_string(arg)
    if hint == "number" {
      return self.ordinary_to_primitive(o, Number)
    }
    if hint != "string" && hint != "default" {
      raise self.type_error("Invalid Date hint")
    }
    return self.ordinary_to_primitive(o, String)
  }
  if self.class_of(o) != CLASS_DATE {
    raise self.type_error("Date method requires a Date")
  }
  let t = self.hidden(o, 0U).as_num()
  if id <= 11U {
    let text = match id {
      4U | 9U => @date.to_string(t, self.date_zone)
      5U | 10U => @date.date_string(t, self.date_zone)
      6U | 11U => @date.time_string(t, self.date_zone)
      7U => @date.utc_string(t)
      _ =>
        match @date.iso_string(t) {
          Some(s) => s
          None => raise self.range_error("Invalid time value")
        }
    }
    return self.str(text)
  }
  if id == 12U || id == 13U {
    return Value::num(t)
  }
  if id == 17U {
    let value = Value::num(@date.clip(self.to_number(arg)))
    self.set_hidden(o, 0U, value)
    return value
  }
  let is_local = id < 30U || (id >= 40U && id < 50U)
  let wall = if is_local { @date.local_time(t, self.date_zone) } else { t }
  if id == 14U {
    return Value::num(((t - wall) / 60000.0).trunc() + 0.0)
  }
  if id != 18U && id < 40U {
    if t.is_nan() {
      return val_nan
    }
    let parts = date_fields(wall)
    if id == 15U {
      return Value::num(parts[0] - 1900.0)
    }
    return Value::num(parts[u32i(id % 10U)])
  }
  // Read the old value before conversion. A valueOf callback may itself
  // change the date. Invalid times can be repaired only by year setters.
  let index = if id == 18U { 0U } else { id % 10U }
  let v = date_fields(wall)
  let max = if id == 18U {
    1U
  } else if index < 3U {
    3U - index
  } else {
    7U - index
  }
  let count = date_clamp_u32(a.argc, 1U, max)
  for i = 0U; i < count; i = i + 1U {
    v[u32i(index + i)] = self.to_number(self.arg(a, i))
  }
  if index != 0U && t.is_nan() {
    return val_nan
  }
  if id == 18U {
    v[0] = @date.full_year(v[0])
  }
  let result = Value::num(compose_date(v, is_local, self.date_zone))
  self.set_hidden(o, 0U, result)
  result
}
