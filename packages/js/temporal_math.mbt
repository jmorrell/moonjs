// Temporal arithmetic: add, subtract, round, until, since, and calendar differences.
// Ported from .upstream/blood-browser/pkg/engine/js/temporal_math.blood.

///|
/// Round on the integer timeline. At negative times a floor day and its
/// nonnegative remainder still identify the two adjacent multiples.
fn Runtime::tp_round_time(
  self : Runtime,
  t : TpTime,
  step : Int64,
  mode : String,
  k : UInt32,
) -> TpTime raise Throw {
  let rem = t.ns % step
  let neg = k == 7U && t.day < 0L
  let mut up = match mode {
    "ceil" | "halfCeil" => true
    "floor" | "halfFloor" => false
    "trunc" | "halfTrunc" => neg
    "expand" | "halfExpand" => !neg
    "halfEven" => (t.ns / step + t.day % 2L * (TP_DAY / step)) % 2L != 0L
    _ => raise self.range_error("Invalid roundingMode")
  }
  if rem == 0L {
    return t
  }
  if mode.has_prefix("half") && rem * 2L != step {
    up = rem * 2L > step
  }
  tp_balance({ ..t, ns: t.ns - rem + (if up { step } else { 0L }) })
}

///|
fn Runtime::tp_add(
  self : Runtime,
  k : UInt32,
  t : TpTime,
  d : TpDuration,
  sign : Int64,
  constrain : Bool,
) -> TpTime raise Throw {
  let time = self.tp_elapsed(d, 4)
  if k == 0U {
    for i = 0; i < 4; i = i + 1 {
      if d.parts[i] != 0.0 {
        raise self.range_error("Cannot add date fields to Instant")
      }
    }
  }
  let mut result = t
  if k == 4U {
    for i = 2; i < 10; i = i + 1 {
      if d.parts[i] != 0.0 {
        raise self.range_error("Expected only years and months")
      }
    }
    result = { ..result, day: result.day - (tp_date(t.cal, t.day).d - 1L) }
    let _ = self.tp_valid(result, 1U)
  }
  if k != 0U &&
    k != 2U &&
    (
      d.parts[0] != 0.0 ||
      d.parts[1] != 0.0 ||
      d.parts[2] != 0.0 ||
      d.parts[3] != 0.0
    ) {
    let loc_wall = self.tp_wall(t)
    let raw_old = tp_date(t.cal, loc_wall.day)
    let old : TpDate = if k == 4U { { ..raw_old, d: 1L } } else { raw_old }
    let shifted_day = self.tp_shift(
        old,
        sign * d.parts[0].to_int64(),
        sign * d.parts[1].to_int64(),
        constrain,
      ) +
      sign * (d.parts[2].to_int64() * 7L + d.parts[3].to_int64())
    if shifted_day < -100000020L || shifted_day > 100000020L {
      raise self.range_error("Date overflow")
    }
    result = self.tp_local({ ..loc_wall, day: shifted_day })
  }
  if k == 1U || k == 4U {
    let extra = time.day + (if time.day < 0L && time.ns != 0L { 1L } else { 0L })
    result = { ..result, day: result.day + sign * extra }
    if k == 4U {
      let _ = self.tp_valid(result, 1U)
    }
    return self.tp_valid(result, k)
  }
  self.tp_valid(
    tp_balance({
      ..t,
      day: result.day + sign * time.day,
      ns: result.ns + sign * time.ns,
    }),
    k,
  )
}

///|
fn Runtime::tp_math(
  self : Runtime,
  k : UInt32,
  op : UInt32,
  t : TpTime,
  x : Value,
  opts : Value,
) -> Value raise Throw {
  if op == 10U || op == 11U {
    let d = self.tp_duration(x)
    let constrain = if k == 0U || k == 2U { true } else { self.tp_constrain(opts) }
    let result = self.tp_add(k, t, d, if op == 10U { 1L } else { -1L }, constrain)
    return self.tp_store(k, result, false)
  }
  if op == 14U {
    if x.is_undefined() || (!x.is_string() && !x.is_object()) {
      raise self.type_error("Missing rounding options")
    }
    let is_str = x.is_string()
    let inc = if is_str { 1L } else { self.tp_read_inc(x) }
    let mode = if is_str {
      "halfExpand"
    } else {
      self.tp_rounding_mode(x, "halfExpand")
    }
    let small_opt = if is_str {
      Some(self.tp_unit(self.to_mbt_string(x)))
    } else {
      self.tp_unit_opt(x, "smallestUnit")
    }
    let i = match small_opt {
      Some(u) => u
      None => raise self.range_error("Missing smallestUnit")
    }
    if i < 3U || i == 10U || (i == 3U && (k == 0U || k == 2U)) {
      raise self.range_error("Invalid rounding unit")
    }
    let scale = tp_scale[u32i(i)]
    let max = if k == 0U {
      TP_DAY / scale
    } else if i == 3U {
      1L
    } else {
      tp_scale[u32i(i - 1U)] / scale
    }
    if inc < 1L || inc > max || (inc == max && i != 3U && k != 0U) || max % inc != 0L {
      raise self.range_error("Invalid roundingIncrement")
    }
    let wall = self.tp_wall(t)
    if k == 6U && i == 3U {
      let start = self.tp_start_of_day(wall)
      let end = self.tp_start_of_day({ ..wall, day: wall.day + 1L })
      let day_len = tp_delta(start, end)
      let elapsed = tp_delta(start, t)
      let day_ns = day_len.day * TP_DAY + day_len.ns
      let el_ns = elapsed.day * TP_DAY + elapsed.ns
      let up = if el_ns == 0L {
        false
      } else {
        match mode {
          "ceil" | "expand" => true
          "floor" | "trunc" => false
          "halfCeil" | "halfExpand" => el_ns * 2L >= day_ns
          _ => el_ns * 2L > day_ns
        }
      }
      return self.tp_store(6U, if up { end } else { start }, false)
    }
    let rounded = self.tp_round_time(wall, inc * scale, mode, k)
    let result = if k == 6U { self.tp_local(rounded) } else { rounded }
    return self.tp_store(k, result, false)
  }
  let other = self.tp_read(k, x, val_undefined)
  if t.cal != other.cal {
    raise self.range_error("Incompatible calendars")
  }
  let mut a = t
  let mut b = other
  if k == 4U && t.day != other.day {
    a = { ..a, day: a.day - (tp_date(t.cal, a.day).d - 1L) }
    b = { ..b, day: b.day - (tp_date(t.cal, b.day).d - 1L) }
    let _ = self.tp_valid(a, 1U)
    let _ = self.tp_valid(b, 1U)
  }
  let largest = self.tp_unit_opt(opts, "largestUnit")
  let inc = self.tp_read_inc(opts)
  let mode = self.tp_rounding_mode(opts, "trunc")
  let smallest = self.tp_unit_opt(opts, "smallestUnit")
  let default_largest : UInt32 = match k {
    0U => 6U
    2U | 6U => 4U
    4U => 0U
    _ => 3U
  }
  let small : UInt32 = match smallest {
    None =>
      if k == 1U {
        3U
      } else if k == 4U {
        1U
      } else {
        9U
      }
    Some(10U) => raise self.range_error("Invalid smallestUnit")
    Some(u) => u
  }
  let big = match largest {
    None | Some(10U) => tp_u32_min(small, default_largest)
    Some(u) => u
  }
  if big > small ||
    ((k == 0U || k == 2U) && big < 4U) ||
    (k == 4U && small > 1U) ||
    (k == 1U && small > 3U) {
    raise self.range_error("Invalid units")
  }
  self.tp_valid_inc(inc, small)
  if k == 6U && big <= 3U && !self.str_eq(t.zone, other.zone) {
    raise self.range_error("Calendar differences require equivalent time zones")
  }
  if tp_cmp(a, b) == 0 {
    return self.tp_store_duration(TpDuration::zero(), false)
  }
  let rounding = if op == 12U {
    mode
  } else {
    match mode {
      "ceil" => "floor"
      "floor" => "ceil"
      "halfCeil" => "halfFloor"
      "halfFloor" => "halfCeil"
      _ => mode
    }
  }
  let result = self.tp_diff(a, b, big, small, inc, rounding)
  if op == 13U {
    for i = 0; i < 10; i = i + 1 {
      result.parts[i] = 0.0 - result.parts[i]
    }
  }
  self.tp_store_duration(result, false)
}

///|
fn Runtime::tp_read_inc(self : Runtime, opts : Value) -> Int64 raise Throw {
  let v = if opts.is_object() {
    self.get_str(opts, "roundingIncrement")
  } else {
    val_undefined
  }
  let n = if v.is_undefined() { 1L } else { self.tp_number(v) }
  if n < 1L || n > 1000000000L {
    raise self.range_error("Invalid increment")
  }
  n
}

///|
fn Runtime::tp_valid_inc(
  self : Runtime,
  n : Int64,
  small : UInt32,
) -> Unit raise Throw {
  if small > 3U {
    let radix = tp_scale[u32i(small - 1U)] / tp_scale[u32i(small)]
    if n >= radix || radix % n != 0L {
      raise self.range_error("Invalid roundingIncrement")
    }
  }
}

///|
fn tp_delta(a : TpTime, b : TpTime) -> TpTime {
  tp_balance({
    day: b.day - a.day,
    ns: b.ns - a.ns,
    zone: val_undefined,
    cal: 0U,
  })
}

///|
fn tp_distance(a : TpTime, b : TpTime) -> Double {
  (b.day - a.day).to_double() + (b.ns - a.ns).to_double() / TP_DAY.to_double()
}

///|
fn Runtime::tp_anchor(
  self : Runtime,
  a : TpTime,
  years : Int64,
  months : Int64,
) -> TpTime raise Throw {
  if years == 0L && months == 0L {
    return a
  }
  let d = TpDuration::zero()
  d.parts[0] = years.to_double()
  d.parts[1] = months.to_double()
  // A PlainDate anchor can be at midnight of the minimum date,
  // where a PlainDateTime cannot be constructed.
  if a.zone.is_undefined() && a.ns == 0L {
    return self.tp_add(1U, a, d, 1L, true)
  }
  self.tp_add(if a.zone.is_string() { 6U } else { 3U }, a, d, 1L, true)
}

///|
// NonISODateSurpasses compares even a nonexistent day (e.g. Feb 30)
// before constraining the anchor. Compare month codes in calendar order,
// placing an inserted month immediately after its ordinary counterpart.
fn tp_month_key(d : TpDate) -> Int64 {
  let code = tp_year_code(d.year, d.m)
  if code < 0L {
    1L - 2L * code
  } else {
    2L * code
  }
}

///|
// DifferenceZonedDateTime chooses a calendar endpoint before taking
// the elapsed remainder. First back off if the starting wall clock
// would pass the destination. Only then resolve gaps and folds. A gap
// can require one more day of correction, but must never undo the first.
fn Runtime::tp_boundary(
  self : Runtime,
  start : TpTime,
  end : TpTime,
) -> (TpTime, TpTime) {
  let a = self.tp_wall(start)
  let b = self.tp_wall(end)
  if a.day == b.day {
    return (a, start)
  }
  let sign = if tp_cmp(start, end) > 0 { -1L } else { 1L }
  let mut day = b.day
  if (a.ns - b.ns) * sign > 0L {
    day = day - sign
  }
  for _i = 0; _i < 3; _i = _i + 1 {
    if day == a.day {
      return (a, start)
    }
    let wall = { ..a, day }
    let instant = self.tp_local(wall)
    if tp_cmp(instant, end).to_int64() * sign <= 0L {
      return (wall, instant)
    }
    day = day - sign
  }
  // No compatible intermediate day: keep the difference in time units.
  (a, start)
}

///|
fn Runtime::tp_whole(
  self : Runtime,
  from_time : TpTime,
  to_time : TpTime,
  include_years : Bool,
  rounding : Bool,
) -> (Int64, Int64) {
  let a = self.tp_wall(from_time)
  let b = if !rounding && a.zone.is_string() {
    self.tp_boundary(from_time, to_time).0
  } else {
    self.tp_wall(to_time)
  }
  let sign = if tp_cmp(from_time, to_time) > 0 { -1L } else { 1L }
  let start = tp_date(a.cal, a.day)
  let end = tp_date(b.cal, b.day)
  let mut years = 0L
  let last = tp_year_length(end.year, end.m)
  let compare_day = if rounding { tp_i64_min(start.d, last) } else { start.d }
  let mut past_day = (compare_day - end.d) * sign > 0L ||
    (compare_day == end.d && (a.ns - b.ns) * sign > 0L)
  if rounding && a.zone.is_string() {
    // For month/year rounding and total(), bracket the destination
    // with actual calendar additions. In a fold the compatible anchor
    // can precede the destination even if its wall clock is later.
    // Conversely a gap may push an otherwise valid month past it.
    // Do not use this ordering for unrounded calendar differences.
    let candidate = { ..a, day: b.day - end.d + compare_day }
    past_day = tp_cmp(self.tp_local(candidate), to_time).to_int64() * sign > 0L
  }
  if include_years {
    years = end.year.y - start.year.y
    let delta = (tp_month_key(start) - tp_month_key(end)) * sign
    if years != 0L && (delta > 0L || (delta == 0L && past_day)) {
      years = years - sign
    }
  }
  let shifted = tp_year(a.cal, start.year.y + years)
  let m = tp_year_ordinal(shifted, tp_year_code(start.year, start.m), true)
  let mut months = end.year.serial + end.m - shifted.serial - m
  if past_day && months * sign > 0L {
    months = months - sign
  }
  if past_day &&
    months == 0L &&
    years != 0L &&
    shifted.serial + m == end.year.serial + end.m {
    years = years - sign
    let prev = tp_year(a.cal, start.year.y + years)
    months = end.year.serial +
      end.m -
      prev.serial -
      tp_year_ordinal(prev, tp_year_code(start.year, start.m), true) -
      sign
  }
  (years, months)
}

///|
fn Runtime::tp_away(
  self : Runtime,
  fraction : Double,
  sign : Int64,
  whole : Int64,
  mode : String,
) -> Bool raise Throw {
  let away = match mode {
    "trunc" | "halfTrunc" => false
    "expand" | "halfExpand" => true
    "floor" | "halfFloor" => sign < 0L
    "ceil" | "halfCeil" => sign > 0L
    "halfEven" => whole % 2L != 0L
    _ => raise self.range_error("Invalid roundingMode")
  }
  if fraction == 0.0 {
    return false
  }
  if mode.has_prefix("half") && fraction != 0.5 {
    return fraction > 0.5
  }
  away
}

///|
///|
/// Bracket `b` between `count * step` and `(count + sign) * step` calendar days
/// from zoned `anchor`, preserving `anchor` itself when displacement is 0 (so
/// DST fold instants are never re-disambiguated).
fn Runtime::tp_zoned_day_window(
  self : Runtime,
  anchor : TpTime,
  b : TpTime,
  step : Int64,
  sign : Int64,
  need_hi : Bool,
) -> (Int64, TpTime, TpTime) raise Throw {
  let anchor_wall = self.tp_wall(anchor)
  let mut count = tp_distance(anchor, b).to_int64() / step
  let at = fn(k : Int64) -> TpTime raise Throw {
    if k == 0L {
      anchor
    } else {
      self.tp_valid(
        self.tp_local({ ..anchor_wall, day: anchor_wall.day + k * step }),
        6U,
      )
    }
  }
  let mut lo_t = at(count)
  while tp_cmp(lo_t, b).to_int64() * sign > 0L {
    count = count - sign
    lo_t = at(count)
  }
  if !need_hi && tp_cmp(lo_t, b) == 0 {
    return (count, lo_t, lo_t)
  }
  let mut hi_t = at(count + sign)
  while tp_cmp(lo_t, b) != 0 && tp_cmp(hi_t, b).to_int64() * sign <= 0L {
    count = count + sign
    lo_t = hi_t
    if !need_hi && tp_cmp(lo_t, b) == 0 {
      return (count, lo_t, lo_t)
    }
    hi_t = at(count + sign)
  }
  (count, lo_t, hi_t)
}

///|
fn tp_whole_days(t : TpTime) -> Int64 {
  if t.day < 0L && t.ns != 0L {
    t.day + 1L
  } else {
    t.day
  }
}

///|
fn Runtime::tp_diff(
  self : Runtime,
  a : TpTime,
  b : TpTime,
  big : UInt32,
  small : UInt32,
  inc : Int64,
  mode : String,
) -> TpDuration raise Throw {
  if a.zone.is_string() && big <= 3U && small > 3U {
    let start = self.tp_wall(a)
    let boundary = self.tp_boundary(a, b)
    let mut wall = boundary.0
    // Remaining time is elapsed time, not another calendar day:
    // a repeated hour can leave 24 hours within a 25-hour day.
    let step = tp_scale[u32i(small)] * inc
    let mut elapsed = self.tp_round_time(tp_delta(boundary.1, b), step, mode, 7U)
    if step > 1L {
      let sign = if tp_cmp(a, b) > 0 { -1L } else { 1L }
      let adjacent = { ..wall, day: wall.day + sign }
      let limit = self.tp_valid(self.tp_local(adjacent), 6U)
      let length = tp_delta(boundary.1, limit)
      if tp_cmp(a, b) != 0 && tp_cmp(elapsed, length).to_int64() * sign >= 0L {
        wall = adjacent
        elapsed = self.tp_round_time(tp_delta(length, elapsed), step, mode, 7U)
      }
    }
    // The intermediate date has already been resolved. Compare
    // these wall dates without a second time-zone conversion.
    let span = if big < 2U {
      self.tp_whole(
        { ..start, zone: val_undefined },
        { ..wall, zone: val_undefined },
        big == 0U,
        false,
      )
    } else {
      (0L, 0L)
    }
    let anchor = if span.0 == 0L && span.1 == 0L {
      start.day
    } else {
      self.tp_shift(tp_date(a.cal, start.day), span.0, span.1, true)
    }
    let mut days = wall.day - anchor
    let result = tp_split(elapsed, 4U)
    result.parts[0] = span.0.to_double()
    result.parts[1] = span.1.to_double()
    if big == 2U {
      result.parts[2] = (days / 7L).to_double()
      days = days % 7L
    }
    result.parts[3] = days.to_double()
    return result
  }
  if (big > 3U || (!a.zone.is_string() && big == 3U)) &&
    (small > 3U || inc == 1L) {
    let r = self.tp_round_time(
      tp_delta(a, b),
      tp_scale[u32i(small)] * inc,
      mode,
      7U,
    )
    return tp_split(r, big)
  }
  let sign = if tp_cmp(a, b) > 0 { -1L } else { 1L }
  let span = if big < 2U {
    self.tp_whole(a, b, big == 0U, small < 2U)
  } else {
    (0L, 0L)
  }
  let mut years = span.0
  let mut months = span.1
  let mut result = TpDuration::zero()
  if small < 2U {
    if small == 0U {
      years = years / inc * inc
      months = 0L
    } else {
      months = months / inc * inc
    }
    let base_time = self.tp_anchor(a, years, months)
    if tp_cmp(base_time, b) != 0 || inc != 1L {
      let y = if small == 0U { years + sign * inc } else { years }
      let m = if small == 0U { 0L } else { months + sign * inc }
      let other = self.tp_anchor(a, y, m)
      let frac = tp_distance(base_time, b) / tp_distance(base_time, other)
      let whole = if small == 0U { years / inc } else { months / inc }
      if self.tp_away(frac, sign, whole, mode) {
        years = y
        months = m
        if big == 0U && small == 1U {
          // Carry across actual year boundaries, not every 12 months.
          let carried = self.tp_whole(a, other, true, true)
          years = carried.0
          months = carried.1
        }
      }
    }
  } else {
    let anchor = self.tp_anchor(a, years, months)
    if small <= 3U {
      let step = (if small == 2U { 7L } else { 1L }) * inc
      let mut count = 0L
      let mut frac = 0.0
      if a.zone.is_string() {
        let (c, lo_t, hi_t) = self.tp_zoned_day_window(
          anchor,
          b,
          step,
          sign,
          inc != 1L,
        )
        count = c
        if tp_cmp(lo_t, b) != 0 {
          frac = tp_distance(lo_t, b) / tp_distance(lo_t, hi_t)
        }
      } else {
        let days = tp_distance(anchor, b)
        count = days.to_int64() / step
        frac = (days - (count * step).to_double()).abs() / step.to_double()
      }
      let mut expanded = false
      if self.tp_away(frac, sign, count, mode) {
        count = count + sign
        expanded = true
      }
      if big < 2U && small == 3U && inc == 1L && expanded {
        let target = { ..anchor, day: anchor.day + count }
        let carried = self.tp_whole(a, target, big == 0U, true)
        if carried.0 != years || carried.1 != months {
          years = carried.0
          months = carried.1
          let new_anchor = self.tp_anchor(a, years, months)
          result.parts[3] = (target.day - new_anchor.day).to_double()
        } else {
          result.parts[3] = count.to_double()
        }
      } else {
        result.parts[u32i(small)] = (count * inc).to_double()
      }
    } else {
      let delta = tp_delta(anchor, b)
      let r = self.tp_round_time(delta, tp_scale[u32i(small)] * inc, mode, 7U)
      if big < 2U && tp_whole_days(r) != tp_whole_days(delta) {
        let target = tp_balance({
          ..anchor,
          day: anchor.day + r.day,
          ns: anchor.ns + r.ns,
        })
        let carried = self.tp_whole(a, target, big == 0U, true)
        if carried.0 != years || carried.1 != months {
          years = carried.0
          months = carried.1
          let new_anchor = self.tp_anchor(a, years, months)
          result = tp_split(tp_delta(new_anchor, target), 3U)
        } else {
          result = tp_split(r, 3U)
        }
      } else {
        result = tp_split(r, 3U)
      }
    }
    if big == 2U && small > 2U {
      result.parts[2] = (result.parts[3] / 7.0).trunc()
      result.parts[3] = result.parts[3] - result.parts[2] * 7.0
    }
  }
  result.parts[0] = years.to_double()
  result.parts[1] = months.to_double()
  result
}
