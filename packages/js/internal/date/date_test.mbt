// Unit and conformance tests for ECMAScript Date math, Date.parse, TZif/POSIX zones,
// and CLDR zone names.
// Ported from .upstream/blood-browser/pkg/engine/js/date_tests.blood and
// .upstream/blood-browser/tests/jsnum/dates.blood.

///|
fn push_u32_be(buf : Array[Byte], v : UInt32) -> Unit {
  buf.push(((v >> 24) & 0xFFU).to_byte())
  buf.push(((v >> 16) & 0xFFU).to_byte())
  buf.push(((v >> 8) & 0xFFU).to_byte())
  buf.push((v & 0xFFU).to_byte())
}

///|
fn push_i64_be(buf : Array[Byte], v : Int64) -> Unit {
  let u = v.reinterpret_as_uint64()
  push_u32_be(buf, (u >> 32).to_uint())
  push_u32_be(buf, (u & 0xFFFF_FFFFUL).to_uint())
}

///|
fn push_ascii(buf : Array[Byte], s : Bytes) -> Unit {
  for i in 0..<s.length() {
    buf.push(s[i])
  }
}

///|
/// Builds a minimal valid TZif v2 file with 0 transitions, 1 UTC type, and the given POSIX footer.
fn make_tzif2_footer(posix : Bytes) -> Bytes {
  let buf : Array[Byte] = []
  for _ in 0..<2 {
    push_ascii(buf, b"TZif2")
    for _ in 0..<31 {
      buf.push(b'\x00')
    }
    push_u32_be(buf, 1U) // typecnt
    push_u32_be(buf, 4U) // charcnt
    push_u32_be(buf, 0U) // utoff = 0
    buf.push(b'\x00') // isdst
    buf.push(b'\x00') // desigidx
    push_ascii(buf, b"UTC\x00")
  }
  buf.push(b'\n')
  push_ascii(buf, posix)
  buf.push(b'\n')
  Bytes::from_array(buf)
}

///|
test "Date clip boundaries and proleptic years" {
  assert_eq(@date.clip(-0.2).reinterpret_as_uint64(), 0UL)
  assert_true(@date.clip(@date.limit + 1.0).is_nan())
  assert_true(@date.clip(-@date.limit - 1.0).is_nan())
  assert_true(@date.clip(@num.nan).is_nan())
  assert_true(@date.clip(@num.inf).is_nan())
  assert_true(@date.clip(-@num.inf).is_nan())
  assert_eq(@date.clip(@date.limit), @date.limit)
  assert_eq(@date.clip(-@date.limit), -@date.limit)
  assert_eq(@date.iso_string(-1.0), Some("1969-12-31T23:59:59.999Z"))
  assert_eq(@date.iso_string(-@date.limit), Some("-271821-04-20T00:00:00.000Z"))
  assert_eq(@date.iso_string(@date.limit), Some("+275760-09-13T00:00:00.000Z"))
  assert_eq(@date.iso_string(@date.limit + 1.0), None)
  assert_eq(@date.iso_string(@num.nan), None)
  assert_eq(@date.parse(b"+275760-09-13T00:00:00.000Z"), @date.limit)
  assert_eq(@date.parse(b"-271821-04-20"), -@date.limit)
  assert_true(@date.parse(b"-000000-01-01T00:00Z").is_nan())
  assert_true(@date.parse(b"2000-02-29T24:00:00.0001Z").is_nan())
  assert_eq(@date.parse(b"2000-02-29T24:00:00.000Z"), @date.parse(b"2000-03"))
  assert_eq(
    @date.parse(b"0000"),
    @date.make_date(@date.make_day(1.0, -12.0, 1.0), 0.0),
  )
  let p = @date.parts(-1L)
  assert_eq(p.weekday, b'\x03')
  assert_eq(p.year, 1969)
  assert_eq(p.month, b'\x0B')
  assert_eq(p.day, b'\x1F')
  assert_eq(p.hour, b'\x17')
  assert_eq(p.minute, b'\x3B')
  assert_eq(p.second, b'\x3B')
  assert_eq(p.ms, (999 : UInt16))
  // Verify Parts fields can be mutated by Intl calendar converters
  p.year += 543
  assert_eq(p.year, 2512)
}

///|
test "Date legacy forms and named zones" {
  let z = @date.Zone::utc()
  assert_eq(z, Default::default())
  assert_eq(
    @date.to_string(0.0, z),
    "Thu Jan 01 1970 00:00:00 GMT+0000 (Coordinated Universal Time)",
  )
  assert_eq(@date.parse_str(@date.to_string(0.0, z)), 0.0)
  assert_eq(@date.parse(b"Jan 1, 1970 12:00 AM GMT"), 0.0)
  assert_eq(@date.parse(b"Jan 1, 1970 12:00 PM GMT"), 43200000.0)
  assert_eq(@date.parse(b"12/31/69 7:00 PM EST"), 0.0)
  assert_eq(@date.parse(b"Wed, 31 Dec 1969 16:00:00 -0800"), 0.0)
  assert_eq(
    @date.parse(b"2024-01-01T03:04:05.123456+05:30"),
    @date.parse(b"2023-12-31T21:34:05.123Z"),
  )
  assert_true(@date.parse(b"2020-01-01T03:04:05+24:00").is_nan())
  assert_eq(@date.parse(b"Jan 1 11:20:60"), @date.parse(b"1960-01-01T11:20Z"))
  assert_true(@date.parse(b"2020-01-01 11:20:60").is_nan())
  assert_true(@date.parse(b"13/30/2020").is_nan())
  assert_true(@date.parse(b"not a date").is_nan())
}

///|
test "TZif truncation, recurring DST, gap and fold" {
  assert_eq(@date.Zone::parse("UTC", b"TZif"), None)
  let b = make_tzif2_footer(b"EST5EDT,M3.2.0,M11.1.0")
  let z = @date.Zone::parse("America/New_York", b).unwrap_or(@date.Zone::utc())
  assert_eq(@date.parse_in(b"2024-03-10", z), @date.parse(b"2024-03-10"))
  assert_eq(
    @date.parse_in(b"2024-03-10T02:30", z),
    @date.parse(b"2024-03-10T07:30Z"),
  )
  assert_eq(
    @date.parse_in(b"2024-03-10T03:30", z),
    @date.parse(b"2024-03-10T07:30Z"),
  )
  assert_eq(
    @date.parse_in(b"2024-11-03T01:30", z),
    @date.parse(b"2024-11-03T05:30Z"),
  )
  assert_eq(
    @date.time_string(@date.parse(b"2024-07"), z),
    "20:00:00 GMT-0400 (Eastern Daylight Time)",
  )
  assert_eq(
    @date.to_string(@date.parse(b"2024-07-01T00:00:00Z"), z),
    "Sun Jun 30 2024 20:00:00 GMT-0400 (Eastern Daylight Time)",
  )
}

///|
test "time zones go by the names Chrome gives them" {
  assert_eq(@date.long_name("America/Jamaica", false), "Eastern Standard Time")
  assert_eq(@date.long_name("Europe/Dublin", true), "Irish Standard Time")
  assert_eq(
    @date.long_name("Australia/Lord_Howe", true),
    "Lord Howe Daylight Time",
  )
  assert_eq(@date.long_name("Asia/Kolkata", false), "India Standard Time")
  assert_eq(@date.long_name("Etc/GMT+5", false), "")
  assert_eq(@date.long_name("Nowhere", false), "")
  assert_eq(@date.Zone::utc().label(0L), "Coordinated Universal Time")
  assert_eq(
    @date.long_name("Antarctica/DumontDUrville", false),
    "Dumont d’Urville Time",
  )
  assert_eq(@date.long_name("Indian/Reunion", false), "Réunion Time")
  assert_eq(@date.long_name("Europe/Istanbul", false), "Türkiye Standard Time")
}

///|
test "civil calendar math and proleptic Gregorian boundaries" {
  assert_true(@date.is_leap(2000))
  assert_true(@date.is_leap(2024))
  assert_true(@date.is_leap(0))
  assert_true(@date.is_leap(-4))
  assert_true(@date.is_leap(-400))
  assert_false(@date.is_leap(1900))
  assert_false(@date.is_leap(2100))
  assert_false(@date.is_leap(-100))
  assert_eq(@date.days_in_month(2024, b'\x02'), b'\x1D')
  assert_eq(@date.days_in_month(2023, b'\x02'), b'\x1C')
  assert_eq(@date.days_in_month(2024, b'\x04'), b'\x1E')
  assert_eq(@date.days_in_month(2024, b'\x01'), b'\x1F')
  assert_eq(@date.days_in_month(2024, b'\x00'), b'\x00')
  assert_eq(@date.days_in_month(2024, b'\x0D'), b'\x00')
  assert_eq(@date.month_short(b'\x01'), "Jan")
  assert_eq(@date.month_short(b'\x0C'), "Dec")
  assert_eq(@date.month_short(b'\x00'), "")
  assert_eq(@date.month_short(b'\x0D'), "")

  let dates : Array[(Int32, Int32, Int32, Int64)] = [
    (-271821, 4, 20, -100000000L),
    (-1, 1, 1, -719893L),
    (-1, 12, 31, -719529L),
    (0, 1, 1, -719528L),
    (0, 2, 29, -719469L),
    (0, 3, 1, -719468L),
    (1, 1, 1, -719162L),
    (1969, 12, 31, -1L),
    (1970, 1, 1, 0L),
    (2000, 2, 29, 11016L),
    (2000, 3, 1, 11017L),
    (2024, 2, 29, 19782L),
    (9999, 12, 31, 2932896L),
    (10000, 1, 1, 2932897L),
    (275760, 9, 13, 100000000L),
  ]
  for entry in dates {
    let (y, m, d, expected_days) = entry
    let mb = m.to_byte()
    let db = d.to_byte()
    assert_eq(@date.days_from_civil(y, mb, db), expected_days)
    assert_eq(@date.civil_from_days(expected_days), (y, mb, db))
  }
}

///|
test "ECMAScript formatting and jsnum date ops" {
  let z = @date.Zone::utc()
  assert_eq(@date.iso_string(0.0), Some("1970-01-01T00:00:00.000Z"))
  assert_eq(@date.utc_string(0.0), "Thu, 01 Jan 1970 00:00:00 GMT")
  assert_eq(@date.utc_string(-1.0), "Wed, 31 Dec 1969 23:59:59 GMT")
  assert_eq(@date.utc_string(-@date.limit), "Tue, 20 Apr -271821 00:00:00 GMT")
  assert_eq(@date.utc_string(@date.limit), "Sat, 13 Sep 275760 00:00:00 GMT")
  assert_eq(
    @date.iso_string(-62167219200000.0),
    Some("0000-01-01T00:00:00.000Z"),
  )
  assert_eq(
    @date.utc_string(-62167219200000.0),
    "Sat, 01 Jan 0000 00:00:00 GMT",
  )
  assert_eq(
    @date.iso_string(-62198755200000.0),
    Some("-000001-01-01T00:00:00.000Z"),
  )
  assert_eq(
    @date.utc_string(-62198755200000.0),
    "Fri, 01 Jan -0001 00:00:00 GMT",
  )
  assert_eq(
    @date.iso_string(253402300799999.0),
    Some("9999-12-31T23:59:59.999Z"),
  )
  assert_eq(
    @date.utc_string(253402300799999.0),
    "Fri, 31 Dec 9999 23:59:59 GMT",
  )
  assert_eq(
    @date.iso_string(253402300800000.0),
    Some("+010000-01-01T00:00:00.000Z"),
  )
  assert_eq(
    @date.utc_string(253402300800000.0),
    "Sat, 01 Jan 10000 00:00:00 GMT",
  )
  assert_eq(@date.utc_string(@num.nan), "Invalid Date")
  assert_eq(@date.date_string(@num.nan, z), "Invalid Date")
  assert_eq(@date.time_string(@num.nan, z), "Invalid Date")
  assert_eq(@date.to_string(@num.nan, z), "Invalid Date")
  assert_eq(@date.date_string(0.0, z), "Thu Jan 01 1970")

  // full_year, make_day, make_time, make_date (dmake / dwall ops)
  assert_eq(@date.full_year(0.0), 1900.0)
  assert_eq(@date.full_year(-0.5), 1900.0)
  assert_eq(@date.full_year(99.9), 1999.0)
  assert_eq(@date.full_year(100.0), 100.0)
  assert_eq(@date.full_year(-1.0), -1.0)
  assert_true(@date.full_year(@num.nan).is_nan())
  assert_eq(
    @date.clip(
      @date.make_date(
        @date.make_day(@date.full_year(70.0), 0.0, 1.0),
        @date.make_time(0.0, 0.0, 0.0, 0.0),
      ),
    ),
    0.0,
  )
  assert_eq(
    @date.clip(
      @date.make_date(
        @date.make_day(2020.0, 1.0, 30.0),
        @date.make_time(0.0, 0.0, 0.0, 0.0),
      ),
    ),
    1583020800000.0,
  )
  assert_eq(
    @date.clip(
      @date.make_date(
        @date.make_day(1970.0, -1.0, 31.0),
        @date.make_time(23.0, 59.0, 59.0, 999.0),
      ),
    ),
    -1.0,
  )
  assert_true(@date.make_day(1000001.0, 0.0, 1.0).is_nan())
  assert_true(@date.make_day(2000.0, 10000001.0, 1.0).is_nan())
  assert_true(@date.make_day(2000.0, 0.0, @num.inf).is_nan())
  assert_true(@date.make_date(@num.inf, 0.0).is_nan())
  assert_true(@date.make_date(0.0, @num.nan).is_nan())
  assert_true(@date.local_time(@date.limit + 1.0, z).is_nan())
  assert_true(@date.utc(@date.limit + 86400001.0, z).is_nan())
}

///|
test "Date.parse ISO and legacy oracle parity with Node" {
  assert_eq(@date.parse(b"2024-01-01T03:04:05.1+0530"), 1704058445100.0)
  assert_eq(@date.parse(b"2024-01-01t03:04z"), 1704078240000.0)
  assert_eq(@date.parse(b"-000001-01-01T00:00:00.000Z"), -62198755200000.0)
  assert_eq(@date.parse(b"01/01/49"), 2493072000000.0)
  assert_eq(@date.parse(b"01/01/50"), -631152000000.0)
  assert_eq(@date.parse(b"15 May 2024 10:20:30 GMT-5"), 1715786430000.0)
  assert_eq(@date.parse(b"15 May 2024 10:20:30 GMT+05:30"), 1715748630000.0)
  assert_eq(@date.parse(b"2020-02-30T00:00:00Z"), 1583020800000.0)
  assert_eq(@date.parse(b"50"), -631152000000.0)
  assert_eq(@date.parse(b"12"), 1007164800000.0)
  assert_eq(
    @date.parse(b"Thu Jan 01 1970 00:00:00 GMT+0000 ((nested) comment)"),
    0.0,
  )
  assert_true(@date.parse(b"2020-01-01 13:00 PM").is_nan())
  assert_true(@date.parse(b"2020-00-01").is_nan())
  assert_true(@date.parse(b"2020-01-00").is_nan())
  assert_true(@date.parse(b"2020-01-01T00:00:00+000").is_nan())
  assert_true(@date.parse(b"1970-01-01) ").is_nan())
  assert_eq(@date.parse_str("2024-01-01T03:04:05.123Z"), 1704078245123.0)
}

///|
test "Southern hemisphere DST and half-hour zone parity with Node" {
  // Australia/Sydney: AEST-10AEDT,M10.1.0,M4.1.0/3
  let sydney_bytes = make_tzif2_footer(b"AEST-10AEDT,M10.1.0,M4.1.0/3")
  let sydney = @date.Zone::parse("Australia/Sydney", sydney_bytes).unwrap()
  assert_eq(sydney.name, "Australia/Sydney")
  // Summer (Jan): AEDT (+11:00)
  let jan = @date.parse_in(b"2024-01-15T12:00:00", sydney)
  assert_eq(jan, 1705280400000.0)
  assert_eq(
    @date.to_string(jan, sydney),
    "Mon Jan 15 2024 12:00:00 GMT+1100 (Australian Eastern Daylight Time)",
  )
  // Autumn fold (Apr 7 02:30): earlier instant (AEDT +11:00)
  let fold = @date.parse_in(b"2024-04-07T02:30:00", sydney)
  assert_eq(fold, 1712417400000.0)
  assert_eq(
    @date.to_string(fold, sydney),
    "Sun Apr 07 2024 02:30:00 GMT+1100 (Australian Eastern Daylight Time)",
  )
  // Winter (Jul): AEST (+10:00)
  let jul = @date.parse_in(b"2024-07-15T12:00:00", sydney)
  assert_eq(jul, 1721008800000.0)
  assert_eq(
    @date.to_string(jul, sydney),
    "Mon Jul 15 2024 12:00:00 GMT+1000 (Australian Eastern Standard Time)",
  )
  // Spring gap (Oct 6 02:30): advances to 03:30 AEDT (+11:00)
  let gap = @date.parse_in(b"2024-10-06T02:30:00", sydney)
  assert_eq(gap, 1728145800000.0)
  assert_eq(gap, @date.parse_in(b"2024-10-06T03:30:00", sydney))
  assert_eq(
    @date.to_string(gap, sydney),
    "Sun Oct 06 2024 03:30:00 GMT+1100 (Australian Eastern Daylight Time)",
  )
  // Verify dwall via make_date + utc matches parse_in for gap and fold
  let wall_gap = @date.make_date(
    @date.make_day(2024.0, 9.0, 6.0),
    @date.make_time(2.0, 30.0, 0.0, 0.0),
  )
  assert_eq(@date.clip(@date.utc(wall_gap, sydney)), gap)
  assert_eq(@date.parse_str_in("2024-07-15T12:00:00", sydney), jul)

  // Asia/Kolkata: IST-5:30 (fixed non-hour offset)
  let kolkata = @date.Zone::parse(
    "Asia/Kolkata",
    make_tzif2_footer(b"IST-5:30"),
  ).unwrap()
  let ms = @date.parse(b"2024-06-15T12:00:00Z")
  assert_eq(@date.local_time(ms, kolkata), 1718472600000.0)
  assert_eq(
    @date.to_string(ms, kolkata),
    "Sat Jun 15 2024 17:30:00 GMT+0530 (India Standard Time)",
  )

  // Fixed zone and GMT offset fallback label
  let fixed = @date.Zone::fixed("Etc/GMT+5", -300L)
  assert_eq(fixed.offset_at(0L), -18000)
  assert_eq(fixed.label(-18000L), "GMT-05:00")
  assert_eq(@date.Zone::fixed("GMT", 0L).label(0L), "Greenwich Mean Time")
}

///|
test "TZif v1, v2 explicit transitions, POSIX Jn/n/quoted rules, and error cases" {
  // TZif v1 with 2 transitions (one negative 32-bit, one positive) and negative offset
  let v1 : Array[Byte] = []
  push_ascii(v1, b"TZif\x00")
  for _ in 0..<27 {
    v1.push(b'\x00')
  }
  push_u32_be(v1, 2U) // timecnt = 2
  push_u32_be(v1, 2U) // typecnt = 2
  push_u32_be(v1, 8U) // charcnt = 8
  push_u32_be(v1, (-1000).reinterpret_as_uint()) // transition 0: -1000
  push_u32_be(v1, 1000U) // transition 1: +1000
  v1.push(b'\x01') // at -1000 -> type 1 (-14400)
  v1.push(b'\x00') // at +1000 -> type 0 (-18000)
  push_u32_be(v1, (-18000).reinterpret_as_uint()) // type 0: -5h
  v1.push(b'\x00')
  v1.push(b'\x00')
  push_u32_be(v1, (-14400).reinterpret_as_uint()) // type 1: -4h
  v1.push(b'\x01')
  v1.push(b'\x04')
  push_ascii(v1, b"EST\x00EDT\x00")
  let z1 = @date.Zone::parse("Custom/V1", Bytes::from_array(v1)).unwrap()
  assert_eq(z1.offset_at(-1001L), -18000)
  assert_eq(z1.offset_at(-1000L), -14400)
  assert_eq(z1.offset_at(999L), -14400)
  assert_eq(z1.offset_at(1000L), -18000)

  // TZif v2 with 64-bit transition before POSIX tail
  let v2 : Array[Byte] = []
  // v1 block: 0 transitions, 1 type
  push_ascii(v2, b"TZif2")
  for _ in 0..<31 {
    v2.push(b'\x00')
  }
  push_u32_be(v2, 1U)
  push_u32_be(v2, 4U)
  push_u32_be(v2, 0U)
  v2.push(b'\x00')
  v2.push(b'\x00')
  push_ascii(v2, b"UTC\x00")
  // v2 block: 1 64-bit transition at 1000000L -> +3600, followed by quoted POSIX tail <+02>-2
  push_ascii(v2, b"TZif2")
  for _ in 0..<27 {
    v2.push(b'\x00')
  }
  push_u32_be(v2, 1U) // timecnt = 1
  push_u32_be(v2, 2U) // typecnt = 2
  push_u32_be(v2, 4U) // charcnt = 4
  push_i64_be(v2, 1000000L)
  v2.push(b'\x01')
  push_u32_be(v2, 0U) // type 0: 0
  v2.push(b'\x00')
  v2.push(b'\x00')
  push_u32_be(v2, 3600U) // type 1: +1h
  v2.push(b'\x00')
  v2.push(b'\x00')
  push_ascii(v2, b"UTC\x00")
  push_ascii(v2, b"\n<+02>-2\n")
  let z2 = @date.Zone::parse("Custom/V2", Bytes::from_array(v2)).unwrap()
  assert_eq(z2.offset_at(999999L), 0)
  assert_eq(z2.offset_at(1000000L), 3600)
  assert_eq(z2.offset_at(1000001L), 7200)

  // POSIX Julian Jn rule (J60 = Mar 1 in both leap and non-leap years) & 0-based n rule
  let z_julian = @date.Zone::parse(
    "Custom/Julian",
    make_tzif2_footer(b"STD0DST-1,J60/0,J300/0"),
  ).unwrap()
  // 2024 is leap: Feb 29 is not DST, Mar 1 is J60 (DST starts at 00:00 UTC)
  assert_eq(
    z_julian.offset_at(@date.days_from_civil(2024, b'\x02', b'\x1D') * 86400L),
    0,
  )
  assert_eq(
    z_julian.offset_at(
      @date.days_from_civil(2024, b'\x03', b'\x01') * 86400L - 1L,
    ),
    0,
  )
  assert_eq(
    z_julian.offset_at(@date.days_from_civil(2024, b'\x03', b'\x01') * 86400L),
    3600,
  )
  // 2023 is non-leap: Feb 28 is J59 (not DST), Mar 1 is J60 (DST starts at 00:00 UTC)
  assert_eq(
    z_julian.offset_at(
      @date.days_from_civil(2023, b'\x03', b'\x01') * 86400L - 1L,
    ),
    0,
  )
  assert_eq(
    z_julian.offset_at(@date.days_from_civil(2023, b'\x03', b'\x01') * 86400L),
    3600,
  )

  let z_zero = @date.Zone::parse(
    "Custom/Zero",
    make_tzif2_footer(b"STD0DST-1,59/0,300/0"),
  ).unwrap()
  // 0-based day 59 in leap year 2024 is Feb 29 (Jan=31, Feb 1..28=28 -> 59 is Feb 29)
  assert_eq(
    z_zero.offset_at(@date.days_from_civil(2024, b'\x02', b'\x1D') * 86400L),
    3600,
  )

  // Rejection cases: bad magic, leapcnt != 0, bad version, bad footer, non-monotonic transitions
  assert_eq(@date.Zone::parse("Bad", b""), None)
  assert_eq(@date.Zone::parse("Bad", make_tzif2_footer(b"BAD")), None)
  assert_eq(
    @date.Zone::parse("Bad", make_tzif2_footer(b"EST5EDT,M13.1.0,M11.1.0")),
    None,
  )
  assert_eq(
    @date.Zone::parse("Bad", make_tzif2_footer(b"EST5EDT,J0,J100")),
    None,
  )

  // Leap-second file (tzh_leapcnt = 1) must be rejected
  let leap_tzif : Array[Byte] = []
  push_ascii(leap_tzif, b"TZif\x00")
  for _ in 0..<23 {
    leap_tzif.push(b'\x00')
  }
  push_u32_be(leap_tzif, 1U) // leapcnt = 1
  push_u32_be(leap_tzif, 0U) // timecnt = 0
  push_u32_be(leap_tzif, 1U) // typecnt = 1
  push_u32_be(leap_tzif, 4U) // charcnt = 4
  push_u32_be(leap_tzif, 0U)
  leap_tzif.push(b'\x00')
  leap_tzif.push(b'\x00')
  push_ascii(leap_tzif, b"UTC\x00")
  assert_eq(@date.Zone::parse("Right", Bytes::from_array(leap_tzif)), None)

  // Non-monotonic transitions must be rejected
  let bad_mono : Array[Byte] = []
  push_ascii(bad_mono, b"TZif\x00")
  for _ in 0..<27 {
    bad_mono.push(b'\x00')
  }
  push_u32_be(bad_mono, 2U)
  push_u32_be(bad_mono, 1U)
  push_u32_be(bad_mono, 4U)
  push_u32_be(bad_mono, 100U)
  push_u32_be(bad_mono, 100U) // equal -> non-monotonic!
  bad_mono.push(b'\x00')
  bad_mono.push(b'\x00')
  push_u32_be(bad_mono, 0U)
  bad_mono.push(b'\x00')
  bad_mono.push(b'\x00')
  push_ascii(bad_mono, b"UTC\x00")
  assert_eq(@date.Zone::parse("NonMono", Bytes::from_array(bad_mono)), None)
}

///|
test "Blood oracle parity for legacy zones, negative years, and POSIX edge rules" {
  assert_eq(@date.parse(b"-000001-01-01 00:00:00"), -62198755200000.0)
  assert_eq(@date.parse(b"1970-01-01 12:34:56.789Z"), 45296789.0)
  assert_eq(@date.parse(b"May 15, 2024 3:45:12.5 pm PDT"), 1715813112500.0)
  assert_eq(@date.parse(b"2024-01-01 11:20:30.123456"), 1704108030123.0)
  assert_eq(@date.parse(b"1970/01/01 00:00:00.999 UT"), 999.0)
  assert_eq(@date.parse(b"1970-01-01 00:00:00 EDT"), 14400000.0)
  assert_eq(@date.parse(b"1970-01-01 00:00:00 CDT"), 18000000.0)
  assert_eq(@date.parse(b"1970-01-01 00:00:00 CST"), 21600000.0)
  assert_eq(@date.parse(b"1970-01-01 00:00:00 MDT"), 21600000.0)
  assert_eq(@date.parse(b"1970-01-01 00:00:00 MST"), 25200000.0)
  assert_eq(@date.parse(b"1970-01-01 00:00:00 PST"), 28800000.0)
  assert_eq(
    @date.clip(
      @date.make_date(
        @date.make_day(@date.full_year(1970.0), -12.0, 1.0),
        @date.make_time(25.0, -60.0, 61.0, -1000.0),
      ),
    ),
    -31449540000.0,
  )
  assert_eq(
    @date.clip(
      @date.make_date(
        @date.make_day(@date.full_year(0.0), 0.0, 1.0),
        @date.make_time(0.0, 0.0, 0.0, 0.0),
      ),
    ),
    -2208988800000.0,
  )
  assert_eq(
    @date.clip(
      @date.make_date(
        @date.make_day(@date.full_year(99.0), 11.0, 31.0),
        @date.make_time(23.0, 59.0, 59.0, 999.0),
      ),
    ),
    946684799999.0,
  )

  // POSIX TZ v3/v4 extended transition times: negative (/-2) and >24h (/26:00)
  let ext_zone = @date.Zone::parse(
    "Custom/Ext",
    make_tzif2_footer(b"STD0DST-2,M3.2.0/-2,M11.1.0/26:00"),
  ).unwrap()
  // M3.2.0 in 2024 is Sun Mar 10; /-2 means Mar 9 22:00 UTC
  let start = @date.days_from_civil(2024, b'\x03', b'\x0A') * 86400L - 7200L
  assert_eq(ext_zone.offset_at(start - 1L), 0)
  assert_eq(ext_zone.offset_at(start), 7200)
  // M11.1.0 in 2024 is Sun Nov 3; /26:00 in DST (+2h) means Nov 4 02:00 local = Nov 4 00:00 UTC
  let end = @date.days_from_civil(2024, b'\x0B', b'\x03') * 86400L +
    26L * 3600L -
    7200L
  assert_eq(ext_zone.offset_at(end - 1L), 7200)
  assert_eq(ext_zone.offset_at(end), 0)
  // Extreme timestamps outside +-9e12s clamp safely to standard offset
  assert_eq(ext_zone.offset_at(-9000000000001L), 0)
  assert_eq(ext_zone.offset_at(9000000000001L), 0)
}
