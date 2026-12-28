// Temporal calendar arithmetic (ISO 8601 + 15 ECMA-402 calendars).
// Ported from .upstream/blood-browser/pkg/engine/js/temporal_calendar.blood.

///|
// The stored day is always ISO. Calendar calculations work on a year
// record and 1-based ordinal months. A negative month code is intercalary
// (e.g. -5 is M05L); 0 means no code supplied.
let tp_cals : ReadOnlyArray[String] = [
  "iso8601", "gregory", "japanese", "buddhist", "roc", "coptic", "ethiopic", "ethioaa",
  "indian", "persian", "hebrew", "chinese", "dangi", "islamic-civil", "islamic-tbla",
  "islamic-umalqura",
]

///|
const TP_CAL_ISO : UInt32 = 0U

///|
const TP_CAL_GREGORY : UInt32 = 1U

///|
const TP_CAL_JAPANESE : UInt32 = 2U

///|
const TP_CAL_BUDDHIST : UInt32 = 3U

///|
const TP_CAL_ROC : UInt32 = 4U

///|
const TP_CAL_COPTIC : UInt32 = 5U

///|
const TP_CAL_ETHIOPIC : UInt32 = 6U

///|
const TP_CAL_ETHIOAA : UInt32 = 7U

///|
const TP_CAL_INDIAN : UInt32 = 8U

///|
const TP_CAL_PERSIAN : UInt32 = 9U

///|
const TP_CAL_HEBREW : UInt32 = 10U

///|
const TP_CAL_CHINESE : UInt32 = 11U

///|
const TP_CAL_DANGI : UInt32 = 12U

///|
const TP_CAL_CIVIL : UInt32 = 13U

///|
const TP_CAL_TBLA : UInt32 = 14U

///|
const TP_CAL_UMM : UInt32 = 15U

///|
fn tp_i64_min(a : Int64, b : Int64) -> Int64 {
  if a < b {
    a
  } else {
    b
  }
}

///|
fn tp_i64_max(a : Int64, b : Int64) -> Int64 {
  if a > b {
    a
  } else {
    b
  }
}

///|
fn tp_i64_clamp(x : Int64, lo : Int64, hi : Int64) -> Int64 {
  if x < lo {
    lo
  } else if x > hi {
    hi
  } else {
    x
  }
}

///|
fn tp_u32_min(a : UInt32, b : UInt32) -> UInt32 {
  if a < b {
    a
  } else {
    b
  }
}

///|
fn tp_u32_clamp(x : UInt32, lo : UInt32, hi : UInt32) -> UInt32 {
  if x < lo {
    lo
  } else if x > hi {
    hi
  } else {
    x
  }
}

///|
fn tp_cal_id(name : String) -> UInt32? {
  if name == "islamicc" {
    return Some(TP_CAL_CIVIL)
  }
  if name == "ethiopic-amete-alem" {
    return Some(TP_CAL_ETHIOAA)
  }
  for i = 0; i < tp_cals.length(); i = i + 1 {
    if name == tp_cals[i] {
      return Some(i2u32(i))
    }
  }
  None
}

///|
fn tp_east(c : UInt32) -> Bool {
  c == TP_CAL_CHINESE || c == TP_CAL_DANGI
}

///|
fn tp_has_era(c : UInt32) -> Bool {
  c != TP_CAL_ISO && !tp_east(c)
}

///|
fn tp_alexandrian(c : UInt32) -> Bool {
  c >= TP_CAL_COPTIC && c <= TP_CAL_ETHIOAA
}

///|
fn tp_floor(a : Int64, b : Int64) -> Int64 {
  a / b - (if a % b < 0L { 1L } else { 0L })
}

///|
priv struct TpYear {
  cal : UInt32
  y : Int64
  first : Int64
  days : Int64
  // Serial number of the first month, for bounded-time month addition.
  serial : Int64
  count : Int64
  leap : Int64
  lengths : Int64
}

///|
priv struct TpDate {
  year : TpYear
  m : Int64
  d : Int64
}

///|
fn tp_hebrew_months(y : Int64) -> Int64 {
  tp_floor(235L * y - 234L, 19L)
}

///|
// Molad Tishri, in parts (1080 per hour) from Monday, 1 Tishri AM 1.
// Defer a late molad, or one which would make an adjacent year too
// long/short. Rosh Hashanah cannot fall on Wednesday, Friday or Sunday.
fn tp_hebrew_start(y : Int64) -> Int64 {
  let months = tp_hebrew_months(y)
  let parts = 5604L + 765433L * months
  let mut day = tp_floor(parts, 25920L)
  let time = parts - day * 25920L
  let mut weekday = (day % 7L + 7L) % 7L
  if time >= 19440L ||
    (
      weekday == 1L &&
      time >= 9924L &&
      tp_hebrew_months(y + 1L) - months == 12L
    ) ||
    (
      weekday == 0L &&
      time >= 16789L &&
      months - tp_hebrew_months(y - 1L) == 13L
    ) {
    day = day + 1L
    weekday = (weekday + 1L) % 7L
  }
  if weekday == 2L || weekday == 4L || weekday == 6L {
    day = day + 1L
  }
  day - 2092590L
}

///|
fn tp_gregorian_year(c : UInt32, y : Int64) -> Int64 {
  if c == TP_CAL_BUDDHIST {
    y - 543L
  } else if c == TP_CAL_ROC {
    y + 1911L
  } else {
    y
  }
}

///|
fn tp_year_start(c : UInt32, y : Int64) -> Int64 {
  if c <= TP_CAL_ROC {
    return tp_day(tp_gregorian_year(c, y), 1L, 1L)
  }
  if tp_alexandrian(c) {
    let cy = y -
      (
        if c == TP_CAL_COPTIC {
          0L
        } else if c == TP_CAL_ETHIOPIC {
          276L
        } else {
          5776L
        }
      )
    return -615558L + 365L * (cy - 1L) + tp_floor(cy, 4L)
  }
  if c == TP_CAL_INDIAN {
    return tp_day(y + 78L, 1L, 1L) + 80L
  }
  if c == TP_CAL_PERSIAN {
    // Solar Hijri 33-year cycle, anchored to 1 Farvardin 1400.
    return 18707L + (y - 1400L) * 365L + tp_floor(8L * y + 21L, 33L) - 340L
  }
  if c == TP_CAL_HEBREW {
    return tp_hebrew_start(y)
  }
  // Tabular Hijri: the astronomical epoch precedes the civil one by a day.
  -492148L -
  (if c == TP_CAL_TBLA { 1L } else { 0L }) +
  354L * (y - 1L) +
  tp_floor(11L * y + 3L, 30L)
}

///|
fn tp_year(c : UInt32, y : Int64) -> TpYear {
  if tp_east(c) || (c == TP_CAL_UMM && y >= 1300L && y <= 1600L) {
    let cycle = if tp_east(c) { tp_floor(y - 1800L, 334L) } else { 0L }
    let i = (
      if tp_east(c) {
        y - 1800L - cycle * 334L
      } else {
        y - 1300L
      }
    ).to_int()
    let row = if c == TP_CAL_CHINESE {
      tp_chinese[i]
    } else if c == TP_CAL_DANGI {
      tp_dangi[i]
    } else {
      tp_umm[i]
    }
    let next = if c == TP_CAL_CHINESE {
      tp_chinese[i + 1]
    } else if c == TP_CAL_DANGI {
      tp_dangi[i + 1]
    } else {
      tp_umm[i + 1]
    }
    let epoch = if c == TP_CAL_CHINESE {
      TP_CHINESE_EPOCH
    } else if c == TP_CAL_DANGI {
      TP_DANGI_EPOCH
    } else {
      TP_UMM_EPOCH
    }
    // Bits 0..12 flag 30-day months, 13..16 give the leap code,
    // 17..31 the month offset, and the high bits the day offset.
    let leap = (row >> 13) & 15L
    let serial = if tp_east(c) {
      cycle * 4131L + ((row >> 17) & 32767L)
    } else {
      y * 12L
    }
    return {
      cal: c,
      y,
      first: epoch + cycle * 121991L + (row >> 32),
      days: (next >> 32) - (row >> 32),
      serial,
      count: if leap == 0L { 12L } else { 13L },
      leap,
      lengths: row & 8191L,
    }
  }
  let first = tp_year_start(c, y)
  let days = tp_year_start(c, y + 1L) - first
  let leap = if c == TP_CAL_HEBREW && days > 360L { 5L } else { 0L }
  let count = if leap != 0L || tp_alexandrian(c) { 13L } else { 12L }
  let serial = if c == TP_CAL_HEBREW { tp_hebrew_months(y) } else { y * count }
  { cal: c, y, first, days, serial, count, leap, lengths: 0L }
}

///|
fn tp_year_code(a : TpYear, m : Int64) -> Int64 {
  if a.leap == 0L || m <= a.leap {
    m
  } else if m == a.leap + 1L {
    0L - a.leap
  } else {
    m - 1L
  }
}

///|
fn tp_year_ordinal(a : TpYear, input : Int64, constrain : Bool) -> Int64 {
  let mut code = input
  if code < 0L {
    if 0L - code == a.leap {
      return a.leap + 1L
    }
    if !constrain {
      return 0L
    }
    code = if a.cal == TP_CAL_HEBREW { 6L } else { 0L - code }
  }
  if a.leap != 0L && code > a.leap {
    code + 1L
  } else {
    code
  }
}

///|
fn tp_year_length(a : TpYear, m : Int64) -> Int64 {
  let c = a.cal
  if c <= TP_CAL_ROC {
    return tp_days(tp_gregorian_year(c, a.y), m)
  }
  if tp_alexandrian(c) {
    return if m == 13L { a.days - 360L } else { 30L }
  }
  if c == TP_CAL_INDIAN {
    return if m == 1L {
      a.days - 335L
    } else if m <= 6L {
      31L
    } else {
      30L
    }
  }
  if c == TP_CAL_PERSIAN {
    return if m == 12L {
      a.days - 336L
    } else if m <= 6L {
      31L
    } else {
      30L
    }
  }
  if c == TP_CAL_HEBREW {
    let code = tp_year_code(a, m)
    if code == 2L {
      return if a.days % 10L == 5L { 30L } else { 29L }
    }
    if code == 3L {
      return if a.days % 10L == 3L { 29L } else { 30L }
    }
    return if code % 2L == 0L { 29L } else { 30L }
  }
  if a.lengths != 0L {
    return 29L + ((a.lengths >> (m - 1L).to_int()) & 1L)
  }
  if m == 12L {
    a.days - 325L
  } else {
    29L + m % 2L
  }
}

///|
fn tp_year_day(a : TpYear, m : Int64, d : Int64) -> Int64 {
  let mut day = a.first + d - 1L
  for i = 1L; i < m; i = i + 1L {
    day = day + tp_year_length(a, i)
  }
  day
}

///|
fn tp_date(c : UInt32, day : Int64) -> TpDate {
  let (iso_y, iso_m, iso_d) = @date.civil_from_days(day)
  let mut y = iso_y.to_int64()
  if c <= TP_CAL_ROC {
    let year = tp_year(c, y - tp_gregorian_year(c, 0L))
    return { year, m: iso_m.to_int64(), d: iso_d.to_int64() }
  }
  // Estimate from the average year, then resolve the exact boundaries.
  let mut a = tp_year(c, 1L)
  let mean = if c >= TP_CAL_CIVIL {
    354.366666667
  } else if c == TP_CAL_HEBREW {
    365.246822
  } else if tp_alexandrian(c) {
    365.25
  } else {
    365.2425
  }
  y = 1L + ((day - a.first).to_double() / mean).floor().to_int64()
  a = tp_year(c, y)
  while a.first > day {
    a = tp_year(c, a.y - 1L)
  }
  while a.first + a.days <= day {
    a = tp_year(c, a.y + 1L)
  }
  let mut d = day - a.first + 1L
  let mut m = 1L
  while m < a.count && d > tp_year_length(a, m) {
    d = d - tp_year_length(a, m)
    m = m + 1L
  }
  { year: a, m, d }
}

///|
let tp_regnal : ReadOnlyArray[String] = [
  "meiji", "taisho", "showa", "heisei", "reiwa",
]

///|
let tp_accession : ReadOnlyArray[Int64] = [
  1868L, 1912L, 1926L, 1989L, 2019L,
]

///|
let tp_eras : ReadOnlyArray[String] = [
  "", "ce", "ce", "be", "roc", "am", "am", "aa", "shaka", "ap", "am", "", "", "ah",
  "ah", "ah",
]

///|
let tp_regnal_starts : ReadOnlyArray[Int64] = [
  18730101L, 19120730L, 19261225L, 19890108L, 20190501L,
]

///|
fn tp_era(d : TpDate) -> (String, Int64) {
  let c = d.year.cal
  let y = d.year.y
  if y <= 0L {
    if c == TP_CAL_GREGORY || c == TP_CAL_JAPANESE {
      return ("bce", 1L - y)
    }
    if c == TP_CAL_ROC {
      return ("broc", 1L - y)
    }
    if c == TP_CAL_ETHIOPIC {
      return ("aa", 5500L + y)
    }
    if c >= TP_CAL_CIVIL {
      return ("bh", 1L - y)
    }
  }
  if c == TP_CAL_JAPANESE && y >= 1873L {
    let stamp = y * 10000L + d.m * 100L + d.d
    let mut i = 4
    while stamp < tp_regnal_starts[i] {
      i = i - 1
    }
    return (tp_regnal[i], y - tp_accession[i] + 1L)
  }
  (tp_eras[u32i(c)], y)
}

///|
fn Runtime::tp_era_year(
  self : Runtime,
  c : UInt32,
  name : String,
  n : Int64,
) -> Int64 raise Throw {
  if n < -300000L || n > 300000L {
    raise self.range_error("Invalid era year")
  }
  if name == tp_eras[u32i(c)] {
    return n
  }
  if c == TP_CAL_JAPANESE {
    for i = 0; i < 5; i = i + 1 {
      if name == tp_regnal[i] {
        return n + tp_accession[i] - 1L
      }
    }
  }
  if c == TP_CAL_GREGORY || c == TP_CAL_JAPANESE {
    if name == "ad" {
      return n
    }
    if name == "bce" || name == "bc" {
      return 1L - n
    }
  }
  if (c == TP_CAL_ROC && name == "broc") || (c >= TP_CAL_CIVIL && name == "bh") {
    return 1L - n
  }
  if c == TP_CAL_ETHIOPIC && name == "aa" {
    return n - 5500L
  }
  raise self.range_error("Unknown era")
}

///|
fn Runtime::tp_check_code(
  self : Runtime,
  c : UInt32,
  code : Int64,
) -> Unit raise Throw {
  if code > 0L && (code <= 12L || (code == 13L && tp_alexandrian(c))) {
    return
  }
  if code < 0L &&
    ((code == -5L && c == TP_CAL_HEBREW) || (code >= -12L && tp_east(c))) {
    return
  }
  raise self.range_error("Invalid calendar monthCode")
}

///|
fn Runtime::tp_regulate(
  self : Runtime,
  year : TpYear,
  m : Int64,
  d : Int64,
  constrain : Bool,
) -> Int64 raise Throw {
  if m < 1L || d < 1L || (!constrain && m > year.count) {
    raise self.range_error("Invalid calendar date")
  }
  let month = tp_i64_min(m, year.count)
  let last = tp_year_length(year, month)
  if !constrain && d > last {
    raise self.range_error("Invalid calendar day")
  }
  tp_year_day(year, month, tp_i64_min(d, last))
}

///|
// Latest occurrence through 1972. ECMA-402 NonISOMonthDayToISOReferenceDate
// table 6 assigns three rare East Asian leap months later reference years.
fn Runtime::tp_reference(
  self : Runtime,
  c : UInt32,
  input : Int64,
  day : Int64,
  constrain : Bool,
) -> Int64 raise Throw {
  let mut code = input
  let mut d = day
  if c <= TP_CAL_ROC {
    return self.tp_civil(1972L, code, d, constrain)
  }
  if tp_east(c) {
    if d > 30L && constrain {
      d = 30L
    }
    if code == -1L ||
      code == -12L ||
      (d == 30L && (code == -2L || code <= -8L)) {
      if !constrain {
        raise self.range_error("No reference date for leap month")
      }
      code = 0L - code
    }
    if code <= -9L && d <= 29L {
      let y = if code == -9L {
        2014L
      } else if code == -10L {
        1984L
      } else {
        2033L
      }
      let a = tp_year(c, y)
      return self.tp_regulate(a, tp_year_ordinal(a, code, false), d, false)
    }
  }
  let end = tp_day(1972L, 12L, 31L)
  let y = tp_date(c, end).year.y
  let mut best = 0L
  let mut max = 0L
  for i = 0L; i < 74L; i = i + 1L {
    let a = tp_year(c, y - i)
    let m = tp_year_ordinal(a, code, false)
    if m == 0L {
      continue
    }
    let length = tp_year_length(a, m)
    let candidate = tp_year_day(a, m, tp_i64_min(length, d))
    if candidate > end {
      continue
    }
    if d <= length {
      return candidate
    }
    if length > max {
      max = length
      best = candidate
    }
  }
  if constrain && max != 0L {
    return best
  }
  raise self.range_error("Invalid month-day")
}

///|
priv struct TpFields {
  mut y : Int64?
  mut era : String?
  mut era_year : Int64?
  mut m : Int64
  mut code : Int64
  mut d : Int64
}

///|
fn TpFields::empty() -> TpFields {
  { y: None, era: None, era_year: None, m: 0L, code: 0L, d: 0L }
}

///|
fn Runtime::tp_resolve_date(
  self : Runtime,
  c : UInt32,
  k : UInt32,
  f : TpFields,
  constrain : Bool,
) -> Int64 raise Throw {
  let mut year = f.y
  let has_era = f.era is Some(_)
  let has_era_year = f.era_year is Some(_)
  if has_era != has_era_year || (k != 4U && f.d == 0L) || (f.m == 0L && f.code == 0L) {
    raise self.type_error("Missing date field")
  }
  match f.era {
    Some(name) => {
      let ey = match f.era_year {
        Some(v) => v
        None => 0L
      }
      let y = self.tp_era_year(c, name, ey)
      match year {
        Some(existing) =>
          if existing != y {
            raise self.range_error("Inconsistent year")
          }
        None => ()
      }
      year = Some(y)
    }
    None => ()
  }
  if year is None && (k != 5U || (c != TP_CAL_ISO && f.m != 0L)) {
    raise self.type_error("Missing year")
  }
  if f.code != 0L {
    self.tp_check_code(c, f.code)
  }
  if year is None && c != TP_CAL_ISO {
    return self.tp_reference(c, f.code, f.d, constrain)
  }
  // ISO MonthDay uses the input year only to determine leap status.
  let y_raw = match year {
    Some(v) => v
    None => 1972L
  }
  let y = if k == 5U && c == TP_CAL_ISO { 2000L + y_raw % 400L } else { y_raw }
  if y < -300000L || y > 300000L {
    raise self.range_error("Calendar year out of range")
  }
  let a = tp_year(c, y)
  let mut m = f.m
  if f.code != 0L {
    let ordinal = tp_year_ordinal(a, f.code, constrain)
    if ordinal == 0L || (m != 0L && m != ordinal) {
      raise self.range_error("Inconsistent month")
    }
    m = ordinal
  }
  let day = self.tp_regulate(a, m, if k == 4U { 1L } else { f.d }, constrain)
  if k != 5U {
    return day
  }
  let actual = tp_date(c, day)
  self.tp_reference(
    c,
    tp_year_code(actual.year, actual.m),
    actual.d,
    constrain,
  )
}

///|
// Shift years by month code (including leap-month substitution), then
// shift ordinal months. Serial numbers avoid a loop per month on large
// durations, even when years have a variable number of months.
fn Runtime::tp_shift(
  self : Runtime,
  date : TpDate,
  years : Int64,
  months : Int64,
  constrain : Bool,
) -> Int64 raise Throw {
  let c = date.year.cal
  let y = date.year.y + years
  if y < -300000L || y > 300000L || months < -7500000L || months > 7500000L {
    raise self.range_error("Date overflow")
  }
  let mut a = tp_year(c, y)
  let mut m = tp_year_ordinal(a, tp_year_code(date.year, date.m), constrain)
  if m == 0L {
    raise self.range_error("Missing leap month")
  }
  if months != 0L {
    let target = a.serial + m - 1L + months
    let approx = if c == TP_CAL_HEBREW {
      tp_floor(target * 19L, 235L) + 1L
    } else if tp_east(c) {
      1800L + tp_floor(target * 334L, 4131L)
    } else {
      tp_floor(target, a.count)
    }
    if approx < -300000L || approx > 300000L {
      raise self.range_error("Date overflow")
    }
    a = tp_year(c, approx)
    while target < a.serial {
      a = tp_year(c, a.y - 1L)
    }
    while target >= a.serial + a.count {
      a = tp_year(c, a.y + 1L)
    }
    m = target - a.serial + 1L
  }
  self.tp_regulate(a, m, date.d, constrain)
}
