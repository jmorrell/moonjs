///|
fn ascii_bytes(s : String) -> Bytes {
  Bytes::makei(s.length(), fn(i) { s.code_unit_at(i).to_byte() })
}

///|
fn num_from(s : String) -> Double {
  @num.from_text(ascii_bytes(s))
}

///|
fn int_from(s : String, radix : Int32) -> Double {
  @num.parse_int(ascii_bytes(s), radix)
}

///|
fn big(s : String) -> @bigint.BigInt {
  match @num.big_from_text(ascii_bytes(s)) {
    Some(v) => v
    None => @num.big_from_i64(-777L)
  }
}

///|
fn show_big(x : @bigint.BigInt?) -> String {
  match x {
    Some(v) => @num.big_to_text(v, 10U)
    None => "none"
  }
}

///|
test "Number::toString changes form at 1e21 and 1e-7" {
  assert_eq(@num.to_text(0.0), "0")
  assert_eq(@num.to_text(-0.0), "0")
  assert_eq(@num.to_text(1.0e20), "100000000000000000000")
  assert_eq(@num.to_text(1.0e21), "1e+21")
  assert_eq(@num.to_text(123456789012345680000.0), "123456789012345680000")
  assert_eq(@num.to_text(0.000001), "0.000001")
  assert_eq(@num.to_text(1.0e-7), "1e-7")
  assert_eq(@num.to_text(1.5e-7), "1.5e-7")
  assert_eq(@num.to_text(5.0e-324), "5e-324")
  assert_eq(@num.to_text(-1.7976931348623157e308), "-1.7976931348623157e+308")
  assert_eq(@num.to_text(1.7976931348623157e308), "1.7976931348623157e+308")
  assert_eq(@num.to_text(1.0e-308), "1e-308")
  assert_eq(@num.to_text(2.2250738585072014e-308), "2.2250738585072014e-308")
  assert_eq(@num.to_text(2.225073858507201e-308), "2.225073858507201e-308")
  assert_eq(@num.to_text(0.1), "0.1")
  assert_eq(@num.to_text(0.2), "0.2")
  assert_eq(@num.to_text(0.1 + 0.2), "0.30000000000000004")
  assert_eq(@num.to_text(@num.nan), "NaN")
  assert_eq(@num.to_text(-@num.nan), "NaN")
  assert_eq(@num.to_text(@num.inf), "Infinity")
  assert_eq(@num.to_text(@num.neg_inf), "-Infinity")
  assert_eq(@num.to_text(9007199254740991.0), "9007199254740991")
  assert_eq(@num.to_text(9007199254740992.0), "9007199254740992")
  let sb = StringBuilder()
  @num.push_text(sb, -42.5)
  assert_eq(sb.to_string(), "-42.5")
  assert_eq(@num.shortest(100.0), @num.Decimal::{ digits: "1", point: 3L, })
  assert_eq(@num.shortest(0.000001), @num.Decimal::{ digits: "1", point: -5L, })
  assert_eq(@num.shortest(1.5e-7), @num.Decimal::{ digits: "15", point: -6L, })
  assert_eq(@num.shortest(5.0e-324), @num.Decimal::{
    digits: "5",
    point: -323L,
  })
}

///|
test "fixed, precise and exponential forms round the exact value" {
  assert_eq(@num.to_fixed(1.005, 2UL), "1.00")
  assert_eq(@num.to_fixed(2.5, 0UL), "3")
  assert_eq(@num.to_fixed(-2.5, 0UL), "-3")
  assert_eq(@num.to_fixed(-0.0000001, 2UL), "-0.00")
  assert_eq(@num.to_fixed(-0.0, 2UL), "0.00")
  assert_eq(@num.to_fixed(1.0e21, 2UL), "1e+21")
  assert_eq(@num.to_fixed(0.000001, 7UL), "0.0000010")
  assert_eq(@num.to_fixed(123.456, 1UL), "123.5")
  assert_eq(@num.to_fixed(0.0, 3UL), "0.000")
  assert_eq(@num.to_fixed(1.0e20, 2UL), "100000000000000000000.00")
  assert_eq(@num.to_fixed(0.096, 1UL), "0.1")
  assert_eq(@num.to_fixed(0.96, 1UL), "1.0")
  assert_eq(@num.to_fixed(1.0e-20, 20UL), "0.00000000000000000001")
  assert_eq(@num.to_precision(123.456, 4UL), "123.5")
  assert_eq(@num.to_precision(0.000001, 7UL), "0.000001000000")
  assert_eq(@num.to_precision(1.0e21, 3UL), "1.00e+21")
  assert_eq(@num.to_precision(9.99, 2UL), "10")
  assert_eq(@num.to_precision(0.0, 3UL), "0.00")
  assert_eq(@num.to_exponential(12345.0, Some(2UL)), "1.23e+4")
  assert_eq(@num.to_exponential(12345.0, None), "1.2345e+4")
  assert_eq(@num.to_exponential(0.0, None), "0e+0")
  assert_eq(@num.to_exponential(0.0, Some(3UL)), "0.000e+0")
  assert_eq(@num.to_exponential(-9.99, Some(1UL)), "-1.0e+1")
}

///|
test "other bases print V8's digits" {
  assert_eq(@num.to_radix(255.0, 16U), "ff")
  assert_eq(@num.to_radix(-0.5, 2U), "-0.1")
  assert_eq(@num.to_radix(-0.0, 16U), "0")
  assert_eq(@num.to_radix(0.1, 3U), "0.0022002200220022002200220022002201")
  // Rounded up into the last digit it keeps.
  assert_eq(
    @num.to_radix(1180591620717411303424.0, 3U),
    "101210022122111122111122201121111000000000000",
  )
}

///|
test "StringToNumber takes whole literals only" {
  assert_eq(num_from(""), 0.0)
  assert_eq(num_from(" \t\n12 "), 12.0)
  assert_eq(num_from("0x1F"), 31.0)
  assert_eq(num_from("0b101"), 5.0)
  assert_eq(num_from("0o77"), 63.0)
  assert_true(num_from("-0x1F").is_nan())
  assert_true(num_from("0x").is_nan())
  assert_true(num_from("1_000").is_nan())
  assert_true(num_from("12px").is_nan())
  assert_true(num_from("inf").is_nan())
  assert_eq(num_from("-Infinity"), @num.neg_inf)
  assert_eq(num_from("+Infinity"), @num.inf)
  assert_eq(num_from(".5e1"), 5.0)
  assert_eq(num_from("5."), 5.0)
  assert_true(num_from(".").is_nan())
  // Overflow & underflow boundaries.
  assert_eq(num_from("1e309"), @num.inf)
  assert_eq(num_from("-1e309"), @num.neg_inf)
  assert_eq(num_from("1.7976931348623159e+308"), @num.inf)
  assert_eq(num_from("1e-1000").reinterpret_as_uint64(), 0UL)
  assert_eq(
    num_from("-1e-1000").reinterpret_as_uint64(),
    0x8000_0000_0000_0000UL,
  )
  assert_eq(num_from("-0").reinterpret_as_uint64(), 0x8000_0000_0000_0000UL)
  // 2^53 + 1 and a sticky bit far below it.
  assert_eq(num_from("0x20000000000001"), 9007199254740992.0)
  assert_eq(
    num_from("0x200000000000010000000000000001"),
    num_from("0x200000000000020000000000000000"),
  )
}

///|
test "parseInt and parseFloat stop at the first bad character" {
  assert_eq(int_from("12px", 10), 12.0)
  assert_eq(int_from("0x1f", 0), 31.0)
  assert_eq(int_from("0x1f", 10), 0.0)
  assert_eq(int_from("z", 36), 35.0)
  assert_true(int_from("9", 8).is_nan())
  assert_true(int_from("1", 37).is_nan())
  assert_true(int_from("", 10).is_nan())
  assert_eq(@num.parse_float(b"3.14abc"), 3.14)
  assert_eq(@num.parse_float(b"1e+"), 1.0)
  assert_eq(@num.parse_float(b"-.5.5"), -0.5)
  assert_true(@num.parse_float(b"e5").is_nan())
  assert_eq(@num.scan_decimal(b"123.45e-2xyz", 0, 12), 9)
  assert_eq(@num.decimal_value(b"123.45e-2xyz", 0, 9), 1.2345)
  // Unicode WhiteSpace and LineTerminator checks.
  assert_true(@num.is_space(0x20U))
  assert_true(@num.is_space(0x0BU))
  assert_true(@num.is_space(0x0CU))
  assert_true(@num.is_space(0xA0U))
  assert_true(@num.is_space(0xFEFFU))
  assert_true(@num.is_space(0x2028U))
  assert_true(@num.is_space(0x2029U))
  assert_true(@num.is_space(0x3000U))
  assert_false(@num.is_space(0x41U))
}

///|
test "integer conversions wrap" {
  assert_eq(@num.to_int32(4294967295.0), -1)
  assert_eq(@num.to_int32(-2147483649.0), 2147483647)
  assert_eq(@num.to_int32(@num.nan), 0)
  assert_eq(@num.to_uint32(-1.5), 4294967295U)
  assert_eq(@num.to_int32(18446744073709551616.0), 0)
  assert_eq(@num.to_int64_mod(-1.0), 0xFFFF_FFFF_FFFF_FFFFUL)
  assert_eq(@num.to_int64_mod(@num.inf), 0UL)
  assert_eq(@num.to_uint8_clamp(0.5), b'\x00')
  assert_eq(@num.to_uint8_clamp(1.5), b'\x02')
  assert_eq(@num.to_uint8_clamp(300.0), b'\xFF')
  assert_eq(@num.to_uint8_clamp(-10.0), b'\x00')
  assert_eq(@num.to_integer(@num.nan), 0.0)
  assert_eq(@num.to_integer(-0.0).reinterpret_as_uint64(), 0UL)
  assert_eq(@num.to_integer(-3.9), -3.0)
  assert_eq(@num.to_length(-5.0), 0UL)
  assert_eq(@num.to_length(1.0e20), 9007199254740991UL)
  assert_eq(@num.relative_index(-2.0, 10UL), 8UL)
  assert_eq(@num.relative_index(-20.0, 10UL), 0UL)
  assert_eq(@num.relative_index(20.0, 10UL), 10UL)
  assert_eq(@num.fmod(5.5, -2.0), 1.5)
  assert_eq(@num.fmod(-1.0e300, 7.0), -1.0)
  assert_true(@num.fmod(5.0, 0.0).is_nan())
}

///|
test "Math gives V8's bits" {
  assert_eq(@num.sin(1.0e+22).reinterpret_as_uint64(), 0xbfeb453ab76bf397UL)
  assert_eq(@num.sin(0.5).reinterpret_as_uint64(), 0x3fdeaee8744b05f0UL)
  assert_eq(@num.cos(-3.7).reinterpret_as_uint64(), 0xbfeb23a2ad7dd937UL)
  assert_eq(
    @num.cos(6381956970095103.0).reinterpret_as_uint64(),
    0x3fea06caf98845eeUL,
  )
  assert_eq(@num.tan(4.0684).reinterpret_as_uint64(), 0x3ff54fc93a5d6618UL)
  assert_eq(@num.tan(0.7).reinterpret_as_uint64(), 0x3feaf406c2fc78aeUL)
  assert_eq(@num.exp(1.5).reinterpret_as_uint64(), 0x4011ed3fe64fc541UL)
  assert_eq(@num.exp(-740.0).reinterpret_as_uint64(), 0x55UL)
  assert_eq(@num.expm1(0.00001).reinterpret_as_uint64(), 0x3ee4f8bc681cdfb6UL)
  assert_eq(@num.log(2.8437).reinterpret_as_uint64(), 0x3ff0b8c1175ab9a6UL)
  assert_eq(@num.log1p(-0.3).reinterpret_as_uint64(), 0xbfd6d3c324e13f4eUL)
  assert_eq(@num.log2(10.0).reinterpret_as_uint64(), 0x400a934f0979a371UL)
  assert_eq(@num.log10(1234.5).reinterpret_as_uint64(), 0x4008bb5faece0c80UL)
  assert_eq(@num.cbrt(-27.5).reinterpret_as_uint64(), 0xc00825b1b6bac03bUL)
  assert_eq(@num.sinh(3.0).reinterpret_as_uint64(), 0x40240926e70949aeUL)
  assert_eq(@num.cosh(710.0).reinterpret_as_uint64(), 0x7fe3e21a464507faUL)
  assert_eq(@num.tanh(0.3).reinterpret_as_uint64(), 0x3fd2a4dda7d914faUL)
  assert_eq(@num.asinh(5.0).reinterpret_as_uint64(), 0x40027fdfac4e4380UL)
  assert_eq(@num.acosh(1.5).reinterpret_as_uint64(), 0x3feecc2caec5160aUL)
  assert_eq(@num.atanh(0.7).reinterpret_as_uint64(), 0x3febc0ed0947fbe8UL)
  assert_eq(@num.asin(0.98).reinterpret_as_uint64(), 0x3ff5ed690583be07UL)
  assert_eq(@num.acos(-0.6).reinterpret_as_uint64(), 0x4001b6e192ebbe44UL)
  assert_eq(@num.atan(2.0).reinterpret_as_uint64(), 0x3ff1b6e192ebbe44UL)
  assert_eq(
    @num.atan2(-1.0, -3.0).reinterpret_as_uint64(),
    0xc0068f095fdf593cUL,
  )
  assert_eq(@num.pow(1.1, -300.5).reinterpret_as_uint64(), 0x3d59a33bdada45b6UL)
  assert_eq(@num.pow(10.0, -310.0).reinterpret_as_uint64(), 0x12688b70e62bUL)
  assert_eq(@num.pow(-3.0, 33.0).reinterpret_as_uint64(), 0xc333bfefa65abb83UL)
}

///|
test "fma is IEEE-754 single-rounded" {
  // Exact cancellation of product and c returns +0.0.
  assert_eq(@num.fma(1.5, 2.0, -3.0).reinterpret_as_uint64(), 0UL)
  // Captures low bits of product that unfused (a * b) - (a * b) would lose!
  let a = 1.0 + 2.220446049250313e-16 // 1 + 2^-52
  let ab = a * a // rounds to 1 + 2^-51, losing 2^-104
  assert_eq(@num.fma(a, a, -ab), 4.930380657631324e-32) // exact 2^-104!
  // Product overflows Double (2e308 > MAX_VALUE), but adding -1e308 brings it back to finite!
  assert_eq(@num.fma(1.0e308, 2.0, -1.0e308), 1.0e308)
  // Product underflows below 2^-1075, but adding to subnormal keeps exact sticky bit!
  assert_eq(@num.fma(5.0e-324, 0.5, 5.0e-324).reinterpret_as_uint64(), 2UL)
  // Exact halfway to subnormal: 0.5 * 5e-324 + 0 = 2^-1075 rounds to even (0),
  // whereas 0.5 * 5e-324 + 5e-324 = 1.5 * 2^-1074 rounds to even (2 * 2^-1074).
  assert_eq(@num.fma(5.0e-324, 0.5, 0.0).reinterpret_as_uint64(), 0UL)
  // Negative subnormal underflow with positive zero preserves -0.0.
  assert_eq(
    @num.fma(-5.0e-324, 0.25, 0.0).reinterpret_as_uint64(),
    0x8000_0000_0000_0000UL,
  )
  // Finite * finite + (-Inf) = -Inf (not NaN even when product overflows).
  assert_eq(@num.fma(1.0e308, 1.0e308, @num.neg_inf), @num.neg_inf)
  // Inf * 0 + 1 = NaN.
  assert_true(@num.fma(@num.inf, 0.0, 1.0).is_nan())
  // Signed zero: (-0) * (+0) + (-0) = -0; (+0) * (+0) + (-0) = +0.
  assert_eq(
    @num.fma(-0.0, 0.0, -0.0).reinterpret_as_uint64(),
    0x8000_0000_0000_0000UL,
  )
  assert_eq(@num.fma(0.0, 0.0, -0.0).reinterpret_as_uint64(), 0UL)
  // Subnormal product + subnormal c.
  assert_eq(@num.fma(5.0e-324, 2.0, 5.0e-324).reinterpret_as_uint64(), 3UL)
  // Double-rounding trap:
  // a = (1 + 2^-52) * 2^-53, b = 1 - 2^-52 => exact a*b = 2^-53 * (1 - 2^-104) = 2^-53 - 2^-157.
  // Unfused: a * b rounds UP to 2^-53; then (1 + 2^-52) + 2^-53 is exact halfway with odd LSB,
  // so it rounds UP to 1 + 2^-51 (0x3ff0_0000_0000_0002).
  // Fused: 1 + 2^-52 + 2^-53 - 2^-157 is strictly below halfway, so it rounds DOWN to 1 + 2^-52!
  let trap_a = 0x3ca0_0000_0000_0001UL.reinterpret_as_double() // (1 + 2^-52) * 2^-53
  let trap_b = 0x3fef_ffff_ffff_fffeUL.reinterpret_as_double() // 1 - 2^-52
  let trap_c = 0x3ff0_0000_0000_0001UL.reinterpret_as_double() // 1 + 2^-52
  assert_eq(
    @num.fma(trap_a, trap_b, trap_c).reinterpret_as_uint64(),
    0x3ff0_0000_0000_0001UL,
  )
  // Verify unfused WOULD double-round wrong!
  assert_eq(
    (trap_a * trap_b + trap_c).reinterpret_as_uint64(),
    0x3ff0_0000_0000_0002UL,
  )
}

///|
test "pow differs from C at infinities" {
  assert_true(@num.pow(1.0, @num.inf).is_nan())
  assert_true(@num.pow(-1.0, @num.neg_inf).is_nan())
  assert_eq(@num.pow(@num.nan, 0.0), 1.0)
  assert_eq(@num.pow(-0.0, -3.0), @num.neg_inf)
  assert_true(@num.pow(-8.0, 0.333).is_nan())
  assert_eq(@num.pow(-2.0, 1023.0), -8.98846567431158e307)
}

///|
test "sumPrecise is exact" {
  let s = @num.ExactSum::new()
  for x in [1.0e308, 1.0e308, 0.1, -1.0e308, -1.0e308, 5.0e-324] {
    s.add(x)
  }
  assert_eq(s.value(), 0.1)
  let none = @num.ExactSum::new()
  none.add(-0.0)
  assert_eq(none.value().reinterpret_as_uint64(), 0x8000_0000_0000_0000UL)
  let inf_sum = @num.ExactSum::new()
  inf_sum.add(@num.inf)
  inf_sum.add(@num.neg_inf)
  assert_true(inf_sum.value().is_nan())
}

///|
test "half precision rounds once" {
  // The nearest single is a tie between two halves; the double isn't.
  assert_eq(@num.f16round(1.0004882812500002), 1.0009765625)
  assert_eq(@num.f16round(65519.99), 65504.0)
  assert_eq(@num.f16round(65520.0), @num.inf)
  assert_eq(@num.f16round(2.98023223876953125e-08), 0.0)
  assert_eq(@num.f16round(2.980232238769532e-08), 5.960464477539063e-08)
  assert_eq(@num.round(-0.5).reinterpret_as_uint64(), 0x8000_0000_0000_0000UL)
  assert_eq(@num.round(2.5), 3.0)
  assert_eq(@num.round(0.49999999999999994), 0.0)
  assert_eq(@num.fround(1.337), 1.3370000123977661)
  assert_eq(@num.sign(-5.0), -1.0)
  assert_eq(@num.sign(5.0), 1.0)
  assert_eq(@num.sign(-0.0).reinterpret_as_uint64(), 0x8000_0000_0000_0000UL)
  assert_eq(@num.hypot([3.0, 4.0]), 5.0)
  assert_eq(@num.hypot([1.0e308, 1.0e308]), 1.4142135623730951e308)
  assert_eq(@num.hypot([@num.nan, @num.inf]), @num.inf)
}

///|
test "reading an exact sum preserves its sign and low bits" {
  let a = @num.ExactSum::new()
  a.add(-1.0e100)
  a.add(1.0)
  assert_eq(a.value(), -1.0e100)
  assert_eq(a.value(), -1.0e100)
  a.add(1.0e100)
  assert_eq(a.value(), 1.0)
}

///|
test "text and numbers convert as BigInt() does" {
  assert_eq(show_big(@num.big_from_text(b" 0x1f ")), "31")
  assert_eq(show_big(@num.big_from_text(b"")), "0")
  assert_eq(show_big(@num.big_from_text(b"-0x1f")), "none")
  assert_eq(show_big(@num.big_from_text(b"-12")), "-12")
  assert_eq(show_big(@num.big_from_text(b"1.5")), "none")
  assert_eq(show_big(@num.big_from_text(b"+")), "none")
  assert_eq(show_big(@num.big_from_literal(b"1_000n")), "1000")
  assert_eq(show_big(@num.big_from_f64(1.0e21)), "1000000000000000000000")
  assert_eq(
    show_big(@num.big_from_f64(9223372036854775808.0)),
    "9223372036854775808",
  )
  assert_eq(
    show_big(@num.big_from_f64(-9223372036854775808.0)),
    "-9223372036854775808",
  )
  assert_eq(show_big(@num.big_from_f64(-0.5)), "none")
  assert_eq(show_big(@num.big_from_f64(@num.inf)), "none")
  assert_eq(@num.big_to_f64(big("9007199254740993")), 9007199254740992.0)
}

///|
test "asIntN and asUintN wrap" {
  assert_eq(show_big(@num.big_as_int_n(8UL, big("255"))), "-1")
  assert_eq(show_big(@num.big_as_uint_n(8UL, big("-1"))), "255")
  assert_eq(
    show_big(@num.big_as_int_n(65UL, big("18446744073709551616"))),
    "-18446744073709551616",
  )
  assert_eq(
    show_big(@num.big_as_uint_n(64UL, big("-1"))),
    "18446744073709551615",
  )
  assert_eq(show_big(@num.big_as_int_n(0UL, big("5"))), "0")
  assert_eq(show_big(@num.big_as_int_n(8UL, big("-128"))), "-128")
}

///|
test "shifts round down and sizes are bounded" {
  assert_eq(show_big(@num.big_shr(big("-5"), big("1"))), "-3")
  assert_eq(
    show_big(@num.big_shr(big("-5"), big("99999999999999999999"))),
    "-1",
  )
  assert_eq(
    show_big(@num.big_shl(big("1"), big("99999999999999999999"))),
    "none",
  )
  assert_eq(show_big(@num.big_pow(big("2"), big("99999999999"))), "none")
  assert_eq(
    show_big(@num.big_pow(big("-1"), big("99999999999999999999"))),
    "-1",
  )
  assert_eq(show_big(@num.big_pow(big("-1"), big("99999999999999999998"))), "1")
  // Negative power-of-2 base must NOT be confused with -1 (bit_length vs mag_bit_len).
  assert_eq(show_big(@num.big_pow(big("-2"), big("3"))), "-8")
  assert_eq(show_big(@num.big_pow(big("-2"), big("4"))), "16")
  assert_eq(show_big(@num.big_div(big("1"), big("0"))), "none")
  assert_eq(show_big(@num.big_rem(big("1"), big("0"))), "none")
  assert_eq(show_big(@num.big_div(big("-7"), big("2"))), "-3")
  assert_eq(show_big(@num.big_rem(big("-7"), big("2"))), "-1")
}

///|
test "a BigInt compares with a Number exactly" {
  assert_eq(
    @num.big_cmp_f64(big("9007199254740993"), 9007199254740992.0),
    Some(1),
  )
  assert_eq(@num.big_cmp_f64(big("1"), 1.5), Some(-1))
  assert_eq(@num.big_cmp_f64(big("1"), @num.nan), None)
  assert_true(@num.big_eq_f64(big("0"), -0.0))
}

///|
test "big_to_limbs and big_from_limbs round-trip cleanly" {
  assert_eq(@num.big_to_limbs(0N), (false, []))
  assert_eq(@num.big_from_limbs(false, []), 0N)
  assert_eq(@num.big_from_limbs(true, [0UL, 0UL]), 0N)
  let samples : Array[@bigint.BigInt] = [
    1N,
    -1N,
    0xFFFF_FFFF_FFFF_FFFFN,
    -0xFFFF_FFFF_FFFF_FFFFN,
    big("0x10000000000000000"),
    big("-0x10000000000000000"),
    big("0x123456789abcdef0fedcba9876543210aabbccddeeff"),
    big("-0x123456789abcdef0fedcba9876543210aabbccddeeff"),
    big("0x1000000000000000000000000000000000000000000000001"),
  ]
  for x in samples {
    let (neg, limbs) = @num.big_to_limbs(x)
    assert_eq(@num.big_from_limbs(neg, limbs), x)
    assert_true(limbs.length() > 0 && limbs[limbs.length() - 1] != 0UL)
  }
  assert_eq(
    @num.big_to_limbs(big("0xaabbccddeeff00111122334455667788")),
    (false, [0x1122334455667788UL, 0xaabbccddeeff0011UL]),
  )
}

///|
test "blood-browser oracle cross-check" {
  assert_eq(@num.to_text(999999999999999900000.0), "999999999999999900000")
  assert_eq(@num.to_fixed(0.0000005, 6UL), "0.000000")
  assert_eq(@num.to_precision(0.000000999, 2UL), "0.0000010")
  let max_val = 1.7976931348623157e308
  let expected_hex = "fffffffffffff8" + String::make(242, '0')
  assert_eq(@num.to_radix(max_val, 16U), expected_hex)
  assert_eq(@num.to_radix(5.0e-324, 2U), "0." + String::make(1073, '0') + "1")
  assert_eq(
    @num.pow(1.0000001, 1.0e7).reinterpret_as_uint64(),
    0x4005bf0a790ce6f2UL,
  )
  assert_eq(
    @num.pow(0.9999999, 1.0e7).reinterpret_as_uint64(),
    0x3fd78b5622a21056UL,
  )
  assert_eq(@num.pow(2.0, -1074.0).reinterpret_as_uint64(), 1UL)
  assert_eq(@num.pow(2.0, -1075.0).reinterpret_as_uint64(), 0UL)
  assert_eq(@num.pow(1.5, 1000.0).reinterpret_as_uint64(), 0x647f2dd011353699UL)
  assert_eq(@num.pow(1.0e-100, 3.2).reinterpret_as_uint64(), 0x7e8UL)
  assert_eq(@num.sin(1.0e100).reinterpret_as_uint64(), 0xbfd85c5e5b929359UL)
  assert_eq(@num.cos(1.0e308).reinterpret_as_uint64(), 0xbfec859a523ff229UL)
  assert_eq(@num.tan(1.0e20).reinterpret_as_uint64(), 0xbfeb06fbbe995394UL)
  assert_eq(@num.log(5.0e-324).reinterpret_as_uint64(), 0xc0874385446d71c3UL)
  assert_eq(@num.log2(5.0e-324).reinterpret_as_uint64(), 0xc090c80000000000UL)
  assert_eq(@num.log10(5.0e-324).reinterpret_as_uint64(), 0xc07434e6420f4374UL)
  assert_eq(@num.cbrt(5.0e-324).reinterpret_as_uint64(), 0x2990000000000000UL)
  assert_eq(
    @num.exp(709.782712893384).reinterpret_as_uint64(),
    0x7fefffffffffff2aUL,
  )
  assert_eq(@num.expm1(-1.0e-16).reinterpret_as_uint64(), 0xbc9cd2b297d889bcUL)
  assert_eq(@num.atanh(0.9999999).reinterpret_as_uint64(), 0x4020cfad9b61ff69UL)
  assert_eq(@num.acosh(1.0e100).reinterpret_as_uint64(), 0x406cde73f84a4f2cUL)
  assert_eq(@num.asinh(-1.0e100).reinterpret_as_uint64(), 0xc06cde73f84a4f2cUL)
  assert_eq(@num.parse_int(Bytes::make(400, b'9'), 10), @num.inf)
  assert_eq(
    show_big(@num.big_as_int_n(64UL, -(1N << 63))),
    "-9223372036854775808",
  )
  assert_eq(show_big(@num.big_as_uint_n(65UL, -1N)), "36893488147419103231")
}
