// ECMAScript Date math, proleptic Gregorian civil calendar conversions,
// and standard Date formatting.
// Ported from .upstream/blood-browser/pkg/engine/js/date.blood.

///|
/// Maximum absolute ECMAScript time value in milliseconds (+/-100,000,000 days).
pub let limit : Double = 8640000000000000.0

///|
let day_ms : Int64 = 86400000L

///|
/// Returns true when `year` is a leap year in the proleptic Gregorian calendar.
pub fn is_leap(year : Int32) -> Bool {
  (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

///|
/// Returns the number of days in 1-based `month` (1..12) of `year`.
pub fn days_in_month(year : Int32, month : Byte) -> Byte {
  match month.to_int() {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => b'\x1F'
    4 | 6 | 9 | 11 => b'\x1E'
    2 => if is_leap(year) { b'\x1D' } else { b'\x1C' }
    _ => b'\x00'
  }
}

///|
let month_short_names : ReadOnlyArray[String] = [
  "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
]

///|
/// Three-letter English month name for a 1-based month (1..12).
pub fn month_short(month : Byte) -> String {
  let idx = month.to_int() - 1
  if idx >= 0 && idx < 12 {
    month_short_names[idx]
  } else {
    ""
  }
}

///|
/// Howard Hinnant's civil-to-days conversion (days since 1970-01-01).
/// `month` is 1..12 and `day` is 1..31.
pub fn days_from_civil(year : Int32, month : Byte, day : Byte) -> Int64 {
  let m = month.to_int64()
  let d = day.to_int64()
  let y = year.to_int64() - (if m <= 2L { 1L } else { 0L })
  let era = (if y >= 0L { y } else { y - 399L }) / 400L
  let yoe = y - era * 400L
  let doy = (153L * (if m > 2L { m - 3L } else { m + 9L }) + 2L) / 5L + d - 1L
  let doe = yoe * 365L + yoe / 4L - yoe / 100L + doy
  era * 146097L + doe - 719468L
}

///|
/// Howard Hinnant's days-to-civil conversion from days since 1970-01-01.
/// Returns `(year, month, day)` with 1-based `month` (1..12) and `day` (1..31).
pub fn civil_from_days(days : Int64) -> (Int32, Byte, Byte) {
  let z = days + 719468L
  let era = (if z >= 0L { z } else { z - 146096L }) / 146097L
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let y = yoe + era * 400L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = doy - (153L * mp + 2L) / 5L + 1L
  let m = if mp < 10L { mp + 3L } else { mp - 9L }
  let year = y + (if m <= 2L { 1L } else { 0L })
  (year.to_int(), m.to_byte(), d.to_byte())
}

///|
/// ECMAScript TimeClip: truncates toward zero, canonicalizes -0 to +0,
/// and returns NaN outside `[-limit, limit]`.
pub fn clip(t : Double) -> Double {
  if t.abs() <= limit {
    t.trunc() + 0.0
  } else {
    @num.nan
  }
}

///|
/// Maps two-digit years `0..99` to `1900..1999`, leaving other values unchanged.
pub fn full_year(y : Double) -> Double {
  let n = y.trunc()
  if n >= 0.0 && n <= 99.0 {
    n + 1900.0
  } else {
    y
  }
}

///|
/// ECMAScript MakeDay(year, month, date) with 0-based `m`.
pub fn make_day(y : Double, m : Double, d : Double) -> Double {
  if !(y.abs() <= 1000000.0 && m.abs() <= 10000000.0 && d.is_finite()) {
    return @num.nan
  }
  let month = m.to_int64()
  let mm = (month % 12L + 12L) % 12L
  let year = y.to_int64() + (month - mm) / 12L
  let first = days_from_civil(year.to_int(), (mm + 1L).to_byte(), b'\x01')
  (first - 1L).to_double() + d.trunc()
}

///|
/// ECMAScript MakeTime(hour, min, sec, ms).
pub fn make_time(h : Double, m : Double, s : Double, ms : Double) -> Double {
  h.trunc() * 3600000.0 + m.trunc() * 60000.0 + s.trunc() * 1000.0 + ms.trunc()
}

///|
/// ECMAScript MakeDate(day, time).
pub fn make_date(days : Double, time : Double) -> Double {
  let result = days * 86400000.0 + time
  if result.is_finite() {
    result
  } else {
    @num.nan
  }
}

///|
/// Decomposed calendar and clock fields. Month is zero-based (0..11); Sunday is 0.
#derive(Eq, Debug)
pub(all) struct Parts {
  mut year : Int32
  mut month : Byte
  mut day : Byte
  mut weekday : Byte
  mut hour : Byte
  mut minute : Byte
  mut second : Byte
  mut ms : UInt16
}

///|
/// Decomposes an integer epoch millisecond timestamp into calendar and clock fields.
pub fn parts(t : Int64) -> Parts {
  let rem = t % day_ms
  let clock = (rem + day_ms) % day_ms
  let days = t / day_ms - (if rem < 0L { 1L } else { 0L })
  let (year, month, day) = civil_from_days(days)
  {
    year,
    month: (month.to_int() - 1).to_byte(),
    day,
    weekday: ((days % 7L + 11L) % 7L).to_byte(),
    hour: (clock / 3600000L).to_byte(),
    minute: (clock / 60000L % 60L).to_byte(),
    second: (clock / 1000L % 60L).to_byte(),
    ms: (clock % 1000L).to_uint16(),
  }
}

///|
/// Converts UTC milliseconds `t` to local wall-clock milliseconds in `zone`.
pub fn local_time(t : Double, zone : Zone) -> Double {
  if !(t.abs() <= limit) {
    return @num.nan
  }
  t + zone.offset_at((t / 1000.0).floor().to_int64()).to_double() * 1000.0
}

///|
/// Local -> UTC. Picks the earlier instant in an overlap and moves forward
/// by the gap when the clock jumps. Both use the offset before the change.
pub fn utc(local_ms : Double, zone : Zone) -> Double {
  if !(local_ms.abs() <= limit + 86400000.0) {
    return @num.nan
  }
  let s = (local_ms / 1000.0).floor().to_int64()
  let early = zone.offset_at(s - 86400L).to_int64()
  let late = zone.offset_at(s + 86400L).to_int64()
  if early == late ||
    zone.offset_at(s - early).to_int64() == early ||
    zone.offset_at(s - late).to_int64() != late {
    return local_ms - early.to_double() * 1000.0
  }
  local_ms - late.to_double() * 1000.0
}

///|
fn pad(n : Int64, width : Int32) -> String {
  let digits = n.to_string()
  if digits.length() >= width {
    return digits
  }
  let sb = StringBuilder(capacity=width)
  for _ in digits.length()..<width {
    sb.write_char('0')
  }
  sb.write_string(digits)
  sb.to_string()
}

///|
fn year_text(y : Int32, iso : Bool) -> String {
  let v = y.to_int64()
  if iso && (v < 0L || v > 9999L) {
    return if v < 0L { "-\{pad(0L - v, 6)}" } else { "+\{pad(v, 6)}" }
  }
  if v < 0L {
    "-\{pad(0L - v, 4)}"
  } else {
    pad(v, 4)
  }
}

///|
fn clock_text(p : Parts) -> String {
  "\{pad(p.hour.to_int64(), 2)}:\{pad(p.minute.to_int64(), 2)}:\{pad(p.second.to_int64(), 2)}"
}

///|
let weekday_names : ReadOnlyArray[String] = [
  "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat",
]

///|
fn weekday_name(p : Parts) -> String {
  weekday_names[p.weekday.to_int()]
}

///|
fn month_name(p : Parts) -> String {
  month_short((p.month.to_int() + 1).to_byte())
}

///|
/// Formats `t` as an ECMAScript ISO 8601 string. `None` means `toISOString` must throw RangeError.
pub fn iso_string(t : Double) -> String? {
  if !(t.abs() <= limit) {
    return None
  }
  let p = parts(t.to_int64())
  let date = "\{year_text(p.year, true)}-\{pad(p.month.to_int64() + 1L, 2)}-\{pad(p.day.to_int64(), 2)}"
  Some("\{date}T\{clock_text(p)}.\{pad(p.ms.to_int64(), 3)}Z")
}

///|
/// Formats `t` as `Date.prototype.toUTCString`.
pub fn utc_string(t : Double) -> String {
  if !(t.abs() <= limit) {
    return "Invalid Date"
  }
  let p = parts(t.to_int64())
  "\{weekday_name(p)}, \{pad(p.day.to_int64(), 2)} \{month_name(p)} \{year_text(p.year, false)} \{clock_text(p)} GMT"
}

///|
/// Formats `t` as `Date.prototype.toDateString` in `zone`.
pub fn date_string(t : Double, zone : Zone) -> String {
  if !(t.abs() <= limit) {
    return "Invalid Date"
  }
  let p = parts(local_time(t, zone).to_int64())
  "\{weekday_name(p)} \{month_name(p)} \{pad(p.day.to_int64(), 2)} \{year_text(p.year, false)}"
}

///|
/// Formats `t` as `Date.prototype.toTimeString` in `zone`.
pub fn time_string(t : Double, zone : Zone) -> String {
  if !(t.abs() <= limit) {
    return "Invalid Date"
  }
  let offset = zone.offset_at((t / 1000.0).floor().to_int64()).to_int64()
  let p = parts(t.to_int64() + offset * 1000L)
  let sign = if offset < 0L { "-" } else { "+" }
  let minutes = (if offset < 0L { 0L - offset } else { offset }) / 60L
  let label = zone.label(offset)
  "\{clock_text(p)} GMT\{sign}\{pad(minutes / 60L, 2)}\{pad(minutes % 60L, 2)} (\{label})"
}

///|
/// Formats `t` as `Date.prototype.toString` in `zone`.
pub fn to_string(t : Double, zone : Zone) -> String {
  if !(t.abs() <= limit) {
    return "Invalid Date"
  }
  "\{date_string(t, zone)} \{time_string(t, zone)}"
}
