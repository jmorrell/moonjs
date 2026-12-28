// Temporal.Duration representation, ISO 8601 duration parsing/formatting, balancing, and total().
// Ported from .upstream/blood-browser/pkg/engine/js/temporal_duration.blood.

///|
/// Durations retain their units (PT60S and PT1M have distinct fields).
/// Exact elapsed-time arithmetic uses integer day and sub-day parts.
priv struct TpDuration {
  parts : FixedArray[Double]
}

///|
fn TpDuration::zero() -> TpDuration {
  { parts: FixedArray::make(10, 0.0) }
}

///|
fn TpDuration::clone(self : TpDuration) -> TpDuration {
  let out : FixedArray[Double] = FixedArray::make(10, 0.0)
  for i = 0; i < 10; i = i + 1 {
    out[i] = self.parts[i]
  }
  { parts: out }
}

///|
fn Runtime::tp_unit(self : Runtime, name : String) -> UInt32 raise Throw {
  for i = 0; i < 10; i = i + 1 {
    let plural = tp_units[i]
    if name == plural ||
      (name.length() + 1 == plural.length() && plural.has_prefix(name)) {
      return i2u32(i)
    }
  }
  raise self.range_error("Invalid Temporal unit")
}

///|
fn tp_sign(d : TpDuration) -> Int {
  for i = 0; i < 10; i = i + 1 {
    let x = d.parts[i]
    if x > 0.0 {
      return 1
    }
    if x < 0.0 {
      return -1
    }
  }
  0
}

///|
fn Runtime::tp_check_duration(
  self : Runtime,
  d : TpDuration,
) -> Unit raise Throw {
  let sign = tp_sign(d).to_double()
  let limit = 9007199254740992L
  for i = 0; i < 10; i = i + 1 {
    let n = d.parts[i]
    if !n.is_finite() || n.trunc() != n || sign * n < 0.0 {
      raise self.range_error("Invalid duration")
    }
    if i < 3 {
      if n.abs() >= 4294967296.0 {
        raise self.range_error("Duration too large")
      }
    } else {
      // Bound each component before decomposing: even a very large
      // finite Number must not wrap its day quotient into Int64.
      let scale = tp_i64_max(1L, TP_SEC / tp_scale[i])
      if n.abs() >= limit.to_double() * scale.to_double() {
        raise self.range_error("Duration too large")
      }
    }
  }
  // A double sum rounds the final nanosecond below 2^53 seconds up
  // to the limit. Compare exact normalized parts, including for -d.
  let t = self.tp_elapsed(d, 3)
  let magnitude = if t.day < 0L {
    tp_balance({ day: 0L - t.day, ns: 0L - t.ns, zone: val_undefined, cal: 0U })
  } else {
    t
  }
  let bound : TpTime = {
    day: limit / 86400L,
    ns: limit % 86400L * TP_SEC,
    zone: val_undefined,
    cal: 0U,
  }
  if tp_cmp(magnitude, bound) >= 0 {
    raise self.range_error("Duration too large")
  }
}

///|
fn Runtime::tp_store_duration(
  self : Runtime,
  d : TpDuration,
  construct : Bool,
) -> Value raise Throw {
  self.tp_check_duration(d)
  let p = if construct {
    self.proto_from_new_target(TP_PROTO + 7U)
  } else {
    self.proto(TP_PROTO + 7U)
  }
  let slots : Array[Value] = Array(capacity=10)
  for i = 0; i < 10; i = i + 1 {
    slots.push(Value::num(d.parts[i] + 0.0))
  }
  self.new_state_object(p, TP_STATE + 7U, slots)
}

///|
fn Runtime::tp_load_duration(self : Runtime, o : Value) -> TpDuration {
  let d = TpDuration::zero()
  for i = 0U; i < 10U; i = i + 1U {
    d.parts[u32i(i)] = self.hidden(o, 1U + i).as_num()
  }
  d
}

///|
let tp_duration_alpha_order : ReadOnlyArray[UInt32] = [
  3U, 4U, 8U, 7U, 5U, 1U, 9U, 6U, 2U, 0U,
]

///|
fn Runtime::tp_duration_fields(
  self : Runtime,
  o : Value,
  initial : TpDuration,
) -> TpDuration raise Throw {
  if !o.is_object() {
    raise self.type_error("Expected a duration-like object")
  }
  let d = initial.clone()
  let mut any = false
  // Alphabetical property access is observable.
  for k = 0; k < tp_duration_alpha_order.length(); k = k + 1 {
    let i = u32i(tp_duration_alpha_order[k])
    let v = self.get_str(o, tp_units[i])
    if !v.is_undefined() {
      let n = self.to_number(v)
      if !n.is_finite() || n.trunc() != n {
        raise self.range_error("Expected an integral field")
      }
      d.parts[i] = n
      any = true
    }
  }
  if !any {
    raise self.type_error("Missing duration fields")
  }
  self.tp_check_duration(d)
  d
}

///|
fn tp_parse_duration(text : String) -> TpDuration? {
  let len = text.length()
  if len == 0 || len > 4096 {
    return None
  }
  for k = 0; k < len; k = k + 1 {
    let c = text.code_unit_at(k).to_int()
    if c >= 128 || c == 0 {
      return None
    }
  }
  let mut i = 0
  let c0 = text.code_unit_at(0).to_int()
  let neg = c0 == 45
  if neg || c0 == 43 {
    i = i + 1
  }
  if i == len || (text.code_unit_at(i).to_int() | 32) != 112 {
    return None
  }
  i = i + 1
  let d = TpDuration::zero()
  let mut time = false
  let mut next = 0
  while i < len {
    if (text.code_unit_at(i).to_int() | 32) == 116 {
      if time {
        return None
      }
      time = true
      i = i + 1
    }
    let start = i
    let mut n = 0.0
    while i < len {
      let ch = text.code_unit_at(i).to_int()
      if ch >= 48 && ch <= 57 {
        n = n * 10.0 + (ch - 48).to_double()
        i = i + 1
      } else {
        break
      }
    }
    if start == i || i == len {
      return None
    }
    let mut frac = 0L
    let sep = text.code_unit_at(i).to_int()
    let partial = sep == 46 || sep == 44
    if partial {
      if !time {
        return None
      }
      i = i + 1
      let mut scale = 100000000L
      while i < len {
        let ch = text.code_unit_at(i).to_int()
        if ch >= 48 && ch <= 57 {
          if scale == 0L {
            return None
          }
          frac = frac + (ch - 48).to_int64() * scale
          scale = scale / 10L
          i = i + 1
        } else {
          break
        }
      }
      if scale == 100000000L || i + 1 != len {
        return None
      }
    }
    let unit_ch = text.code_unit_at(i).to_int() | 32
    let index = match unit_ch {
      121 => 0 // 'y'
      109 => if time { 5 } else { 1 } // 'm'
      119 => 2 // 'w'
      100 => 3 // 'd'
      104 => 4 // 'h'
      115 => 6 // 's'
      _ => return None
    }
    if index < next || time != (index >= 4) {
      return None
    }
    d.parts[index] = n
    next = index + 1
    i = i + 1
    if frac != 0L {
      let mut ns = frac * (tp_scale[index] / TP_SEC)
      for j = next; j < 10; j = j + 1 {
        d.parts[j] = (ns / tp_scale[j]).to_double()
        ns = ns % tp_scale[j]
      }
    }
  }
  if next == 0 {
    return None
  }
  if neg {
    for j = 0; j < 10; j = j + 1 {
      d.parts[j] = -d.parts[j]
    }
  }
  Some(d)
}

///|
fn Runtime::tp_duration(self : Runtime, v : Value) -> TpDuration raise Throw {
  if self.is_state(v, TP_STATE + 7U) {
    return self.tp_load_duration(v)
  }
  if !v.is_string() {
    return self.tp_duration_fields(v, TpDuration::zero())
  }
  if self.str_len(v) > 4096U {
    raise self.range_error("Invalid duration string")
  }
  let d = match tp_parse_duration(self.to_mbt_string(v)) {
    Some(x) => x
    None => raise self.range_error("Invalid duration string")
  }
  self.tp_check_duration(d)
  d
}

///|
fn Runtime::tp_elapsed(
  self : Runtime,
  d : TpDuration,
  first : Int,
) -> TpTime raise Throw {
  let mut day = 0L
  let mut ns = 0L
  for i = first; i < 10; i = i + 1 {
    let x = d.parts[i]
    if x == 0.0 {
      continue
    }
    if i < 3 {
      raise self.range_error("A calendar unit requires relativeTo")
    }
    let per_day = TP_DAY / tp_scale[i]
    if x.abs() < 9007199254740992.0 {
      let xi = x.to_int64()
      day = day + xi / per_day
      ns = ns + xi % per_day * tp_scale[i]
    } else {
      let b = match @num.big_from_f64(x) {
        Some(v) => v
        None => raise self.range_error("Duration overflow")
      }
      let pd = @num.big_from_i64(per_day)
      day = day + big_to_i64(b / pd)
      ns = ns + big_to_i64(b % pd) * tp_scale[i]
    }
  }
  tp_balance({ day, ns, zone: val_undefined, cal: 0U })
}

///|
fn tp_split(t : TpTime, largest : UInt32) -> TpDuration {
  let d = TpDuration::zero()
  let sign = if t.day < 0L { -1L } else { 1L }
  let pos = tp_balance({
    day: sign * t.day,
    ns: sign * t.ns,
    zone: val_undefined,
    cal: 0U,
  })
  let mut ns = pos.ns
  let li = u32i(largest)
  for i = li; i < 10; i = i + 1 {
    let scale = tp_scale[i]
    let n = ns / scale
    if i == li {
      let per_day = TP_DAY / scale
      // Compute the entire integer before the one rounding to Number.
      let count = if pos.day <= (9223372036854775807L - n) / per_day {
        (pos.day * per_day + n).to_double()
      } else {
        @num.big_to_f64(
          @num.big_from_i64(pos.day) * @num.big_from_i64(per_day) +
          @num.big_from_i64(n),
        )
      }
      d.parts[i] = count * sign.to_double()
    } else {
      d.parts[i] = (n * sign).to_double()
    }
    ns = ns % scale
  }
  d
}

///|
let tp_duration_letters : ReadOnlyArray[String] = ["Y", "M", "W", "D", "H", "M"]

///|
fn Runtime::tp_duration_text(
  self : Runtime,
  input : TpDuration,
  o : Value,
) -> String raise Throw {
  let mut count = self.tp_precision(o)
  let mode = self.tp_rounding_mode(o, "trunc")
  match self.tp_unit_opt(o, "smallestUnit") {
    Some(idx) => {
      if idx < 6U || idx == 10U {
        raise self.range_error("Invalid smallestUnit")
      }
      count = (u32i(idx).to_int64() - 6L) * 3L
    }
    None => ()
  }
  // Round the time portion on the exact timeline, then carry into
  // the largest input unit, never past days into calendar units.
  let d = input.clone()
  let mut step = 1L
  if count >= 0L {
    for _i = count; _i < 9L; _i = _i + 1L {
      step = step * 10L
    }
  }
  let rounded = self.tp_round_time(self.tp_elapsed(input, 3), step, mode, 7U)
  if step != 1L {
    let largest = tp_u32_clamp(tp_largest(input), 3U, 6U)
    let balanced = tp_split(rounded, largest)
    for i = 3; i < 10; i = i + 1 {
      d.parts[i] = balanced.parts[i]
    }
    self.tp_check_duration(d)
  }
  let sb = StringBuilder()
  sb.write_string(if tp_sign(d) < 0 { "-P" } else { "P" })
  let mut time = false
  for i = 0; i < 6; i = i + 1 {
    if d.parts[i] == 0.0 {
      continue
    }
    if i >= 4 && !time {
      sb.write_char('T')
      time = true
    }
    sb.write_string(@num.to_text(d.parts[i].abs()))
    sb.write_string(tp_duration_letters[i])
  }
  let t = self.tp_elapsed(d, 6)
  let sign = if t.day < 0L { -1L } else { 1L }
  let pos = tp_balance({
    day: sign * t.day,
    ns: sign * t.ns,
    zone: val_undefined,
    cal: 0U,
  })
  if pos.day != 0L || pos.ns != 0L || count >= 0L || tp_sign(d) == 0 {
    if !time {
      sb.write_char('T')
    }
    let secs = pos.day * 86400L + pos.ns / TP_SEC
    sb.write_string("\{secs}\{tp_fraction(pos.ns, count)}S")
  }
  sb.to_string()
}

///|
fn Runtime::tp_duration_call(
  self : Runtime,
  op : UInt32,
  a : Args,
) -> Value raise Throw {
  let x = self.arg(a, 0U)
  if op == 0U {
    let d = TpDuration::zero()
    for i = 0U; i < 10U; i = i + 1U {
      let v = self.arg(a, i)
      if !v.is_undefined() {
        let n = self.to_number(v)
        if !n.is_finite() || n != n.trunc() {
          raise self.range_error("Expected an integral duration")
        }
        d.parts[u32i(i)] = n
      }
    }
    return self.tp_store_duration(d, true)
  }
  let d = if op < 3U {
    self.tp_duration(x)
  } else {
    self.tp_load_duration(self.this_val(a))
  }
  if op == 1U {
    return self.tp_store_duration(d, false)
  }
  if op >= 40U {
    return Value::num(d.parts[u32i(op - 40U)])
  }
  if op == 38U {
    return Value::int(tp_sign(d))
  }
  if op == 39U {
    return Value::bool(tp_sign(d) == 0)
  }
  if op == 15U {
    let result = self.tp_duration_fields(x, d)
    return self.tp_store_duration(result, false)
  }
  if op == 35U || op == 36U {
    let out = d.clone()
    for i = 0; i < 10; i = i + 1 {
      out.parts[i] = if op == 35U { out.parts[i].abs() } else { -out.parts[i] }
    }
    return self.tp_store_duration(out, false)
  }
  if op >= 5U && op <= 7U {
    let text = self.tp_duration_text(d, if op == 5U { x } else { val_undefined })
    return self.str(text)
  }
  if op == 37U || op == 14U {
    return self.tp_duration_round(d, x, op == 37U)
  }
  let other = self.tp_duration(if op == 2U { self.arg(a, 1U) } else { x })
  if op == 2U {
    let rel = self.tp_relative(self.arg(a, 2U))
    let mut same = true
    for i = 0; i < 10; i = i + 1 {
      if d.parts[i] != other.parts[i] {
        same = false
        break
      }
    }
    if same {
      return Value::int(0)
    }
    match rel {
      Some(start) => {
        let has_cal = tp_largest(d) < 3U || tp_largest(other) < 3U
        let has_days = d.parts[3] != 0.0 || other.parts[3] != 0.0
        if has_cal || (start.zone.is_string() && has_days) {
          let kind = if start.zone.is_string() { 6U } else { 8U }
          let left = self.tp_add(kind, start, d, 1L, true)
          let right = self.tp_add(kind, start, other, 1L, true)
          return Value::int(tp_cmp(left, right))
        }
      }
      None => ()
    }
  }
  let left = self.tp_elapsed(d, 0)
  let right = self.tp_elapsed(other, 0)
  if op == 2U {
    return Value::int(tp_cmp(left, right))
  }
  let sign = if op == 10U { 1L } else { -1L }
  let total = tp_balance({
    day: left.day + sign * right.day,
    ns: left.ns + sign * right.ns,
    zone: val_undefined,
    cal: 0U,
  })
  self.tp_store_duration(
    tp_split(total, tp_u32_min(tp_largest(d), tp_largest(other))),
    false,
  )
}

///|
fn tp_largest(d : TpDuration) -> UInt32 {
  for i = 0; i < 10; i = i + 1 {
    if d.parts[i] != 0.0 {
      return i2u32(i)
    }
  }
  9U
}

///|
fn Runtime::tp_relative(self : Runtime, opts : Value) -> TpTime? raise Throw {
  if opts.is_undefined() {
    return None
  }
  if !opts.is_object() {
    raise self.type_error("Expected options")
  }
  let x = self.get_str(opts, "relativeTo")
  if x.is_undefined() {
    return None
  }
  if self.is_state(x, TP_STATE + 6U) || self.is_state(x, TP_STATE + 1U) {
    return Some(self.tp_load(x))
  }
  if self.is_state(x, TP_STATE + 3U) {
    return Some({ ..self.tp_load(x), ns: 0L })
  }
  if x.is_object() {
    return Some(self.tp_fields(6U, x, val_undefined, None, relative=true))
  }
  if !x.is_string() {
    raise self.type_error("Expected an ISO string or object")
  }
  let text = self.to_mbt_string(x)
  let zoned = tp_parse(text, 6U) is Some(_)
  Some(self.tp_read(if zoned { 6U } else { 1U }, x, val_undefined))
}

///|
fn tp_calendar_fraction(
  n : Int64,
  base_time : TpTime,
  end : TpTime,
  other : TpTime,
) -> Double {
  if tp_cmp(base_time, end) == 0 {
    return n.to_double()
  }
  let rem = tp_epoch(tp_delta(base_time, end))
  let span_ns = tp_epoch(tp_delta(base_time, other)).abs()
  tp_exact_ratio(@num.big_from_i64(n) * span_ns + rem, span_ns)
}

///|
fn Runtime::tp_duration_round(
  self : Runtime,
  d : TpDuration,
  opts : Value,
  total : Bool,
) -> Value raise Throw {
  if opts.is_undefined() || (!opts.is_string() && !opts.is_object()) {
    raise self.type_error("Missing options")
  }
  let is_str = opts.is_string()
  let max_unit = if !total && !is_str {
    self.tp_unit_opt(opts, "largestUnit")
  } else {
    None
  }
  let relative = if is_str { None } else { self.tp_relative(opts) }
  let inc = if total || is_str { 1L } else { self.tp_read_inc(opts) }
  let mode = if total || is_str {
    "halfExpand"
  } else {
    self.tp_rounding_mode(opts, "halfExpand")
  }
  let parsed_unit = if is_str {
    Some(self.tp_unit(self.to_mbt_string(opts)))
  } else {
    self.tp_unit_opt(opts, if total { "unit" } else { "smallestUnit" })
  }
  if parsed_unit is None && (is_str || total || max_unit is None) {
    raise self.range_error("Missing unit")
  }
  let unit = match parsed_unit {
    Some(10U) => raise self.range_error("Invalid unit")
    Some(u) => u
    None => 9U
  }
  let big = match max_unit {
    Some(u) if u < 10U => u
    _ => tp_u32_min(unit, tp_largest(d))
  }
  if !total {
    if big > unit {
      raise self.range_error("Invalid unit order")
    }
    self.tp_valid_inc(inc, unit)
    if inc > 1L && unit <= 3U && big != unit {
      raise self.range_error("Invalid roundingIncrement for calendar unit")
    }
  }
  let start = match relative {
    Some(r) => r
    None => TpTime::zero()
  }
  if relative is Some(_) && !start.zone.is_string() && tp_sign(d) == 0 {
    return if total {
      Value::num(0.0)
    } else {
      self.tp_store_duration(TpDuration::zero(), false)
    }
  }
  let end = if relative is Some(_) {
    if !start.zone.is_string() {
      let _ = self.tp_valid(start, 3U)
    }
    let kind = if start.zone.is_string() { 6U } else { 3U }
    self.tp_add(kind, start, d, 1L, true)
  } else {
    if unit < 3U || (!total && big < 3U) {
      raise self.range_error("Calendar unit needs relativeTo")
    }
    self.tp_elapsed(d, 0)
  }
  if total {
    if unit < 2U {
      let span = self.tp_whole(start, end, unit == 0U, true)
      let n = if unit == 0U { span.0 } else { span.1 }
      let base_time = self.tp_anchor(
        start,
        span.0,
        if unit == 0U { 0L } else { n },
      )
      if tp_cmp(base_time, end) == 0 {
        return Value::num(n.to_double())
      }
      let sign = if tp_cmp(start, end) > 0 { -1L } else { 1L }
      let other = self.tp_anchor(
        start,
        if unit == 0U { n + sign } else { 0L },
        if unit == 0U { 0L } else { n + sign },
      )
      return Value::num(tp_calendar_fraction(n, base_time, end, other))
    }
    if start.zone.is_string() && (unit == 2U || unit == 3U) {
      let step_days = if unit == 2U { 7L } else { 1L }
      let sign = if tp_cmp(start, end) > 0 { -1L } else { 1L }
      let (n, base_time, other) = self.tp_zoned_day_window(
        start,
        end,
        step_days,
        sign,
        true,
      )
      return Value::num(tp_calendar_fraction(n, base_time, end, other))
    }
    let diff = tp_delta(start, end)
    return Value::num(tp_total_ratio(diff, tp_scale[u32i(unit)]))
  }
  let result = self.tp_diff(start, end, big, unit, inc, mode)
  self.tp_store_duration(result, false)
}

///|
// Round a rational quotient `num / denom` to IEEE-754 double in a single rounding.
// Direct f64 division is exact when both operands fit in 53 bits; otherwise
// shift so the integer quotient has at least 60 significant bits (and >= 110
// fractional bits), folding any non-zero remainder into the sticky LSB.
fn tp_exact_ratio(num : @bigint.BigInt, denom : @bigint.BigInt) -> Double {
  if num.is_zero() {
    return 0.0
  }
  let is_neg = num < 0N
  let magnitude = if is_neg { -num } else { num }
  if magnitude.bit_length() <= 53 && denom.bit_length() <= 53 {
    let q = @num.big_to_f64(magnitude) / @num.big_to_f64(denom)
    return if is_neg { -q } else { q }
  }
  let min_shift = denom.bit_length() - magnitude.bit_length() + 60
  let shift = if min_shift > 110 { min_shift } else { 110 }
  let shifted = magnitude << shift
  let q = shifted / denom
  let r = shifted % denom
  let sticky = !r.is_zero() && (q.to_uint64() & 1UL) == 0UL
  let bits = if sticky { q + 1N } else { q }
  let factor = ((1023UL - shift.to_uint64()) << 52).reinterpret_as_double()
  let result = @num.big_to_f64(bits) * factor
  if is_neg {
    -result
  } else {
    result
  }
}

///|
fn tp_total_ratio(diff : TpTime, scale : Int64) -> Double {
  tp_exact_ratio(tp_epoch(diff), @num.big_from_i64(scale))
}
