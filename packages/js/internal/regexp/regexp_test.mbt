// ECMAScript 2026 (with Annex B) RegExp engine tests.
// Ported from .upstream/blood-browser/pkg/engine/js/regexp_tests.blood and expanded
// with ReDoS budget containment, Unicode property escapes, `v` set operations,
// lookbehind, named captures, `d` indices, and Annex B coverage.

///|
fn to_u16(s : String) -> Array[UInt16] {
  let out : Array[UInt16] = Array(capacity=s.length())
  for i in 0..<s.length() {
    out.push(s[i])
  }
  out
}

///|
fn re(pattern : String, flags : String) -> @regexp.Regex raise @regexp.RegExpError {
  @regexp.compile(to_u16(pattern)[:], flags)
}

///|
fn is_err(pattern : String, flags : String) -> Bool {
  try {
    let _ = re(pattern, flags)
    false
  } catch {
    @regexp.RegExpError(_) => true
  }
}

///|
fn check_match(
  pattern : String,
  flags : String,
  text : String,
  expected : Array[Int64],
) -> Unit raise {
  let r = re(pattern, flags)
  let caps : Array[Int64] = []
  let s = @regexp.Scratch::new()
  let units = to_u16(text)
  let want : @regexp.Outcome = if expected.is_empty() {
    @regexp.Outcome::NoMatch
  } else {
    @regexp.Outcome::Match
  }
  // Test ArrayView[UInt16]
  assert_eq(r.exec(units[:], 0UL, caps, s, @regexp.STEPS), want)
  if want == @regexp.Outcome::Match {
    assert_eq(caps, expected)
  }
  // Test String and StringView directly
  assert_eq(r.exec(text, 0UL, caps, s, @regexp.STEPS), want)
  if want == @regexp.Outcome::Match {
    assert_eq(caps, expected)
  }
  assert_eq(r.exec(text[:], 0UL, caps, s, @regexp.STEPS), want)
  if want == @regexp.Outcome::Match {
    assert_eq(caps, expected)
  }
  // If Latin-1 representable, also test Bytes, BytesView, and ArrayView[Byte]
  let bytes_arr : Array[Byte] = []
  for c in units {
    if c > 255 {
      return
    }
    bytes_arr.push(c.to_byte())
  }
  let bytes = Bytes::from_array(bytes_arr[:])
  assert_eq(r.exec(bytes[:], 0UL, caps, s, @regexp.STEPS), want)
  if want == @regexp.Outcome::Match {
    assert_eq(caps, expected)
  }
  assert_eq(r.exec(bytes, 0UL, caps, s, @regexp.STEPS), want)
  if want == @regexp.Outcome::Match {
    assert_eq(caps, expected)
  }
  assert_eq(r.exec(bytes_arr[:], 0UL, caps, s, @regexp.STEPS), want)
  if want == @regexp.Outcome::Match {
    assert_eq(caps, expected)
  }
}

///|
test "regexp captures are cleared on repetition, restored on backtracking" {
  check_match("(a(b)?)+", "", "aba", [0L, 3L, 2L, 3L, -1L, -1L])
  check_match("(?:(?<x>a)|(?<x>b))+ \\k<x>", "d", "ab b", [
    0L, 4L, -1L, -1L, 1L, 2L,
  ])
  check_match("(a*){2,4}?", "", "aaa", [0L, 3L, 3L, 3L])
  check_match("(a?)*", "", "", [0L, 0L, -1L, -1L])
}

///|
test "regexp assertions match in their own direction, atomically" {
  check_match("(?<=([ab]+)([bc]+))$", "", "abc", [3L, 3L, 0L, 1L, 1L, 3L])
  check_match("(?=(a+))a*b\\1", "", "baabac", [2L, 5L, 2L, 3L])
  check_match("(?!(a))b\\1", "", "b", [0L, 1L, -1L, -1L])
}

///|
test "regexp case closure, properties and string sets" {
  check_match("(?i-s:k\\w+)", "u", "\u{212A}\u{017F}A", [0L, 3L])
  check_match("(?i:k)", "", "\u{212A}", [])
  check_match(
    "[\\p{Script_Extensions=Hira}--\\p{sc=Hira}]",
    "v",
    "\u{3042}\u{30FC}",
    [1L, 2L],
  )
  check_match("\\p{RGI_Emoji}+", "v", "a\u{1F1EB}\u{1F1F7}\u{1F469}\u{200D}\u{1F4BB}", [
    1L, 10L,
  ])
  check_match("[\\q{abc|ab|}]c", "v", "abc", [0L, 3L])
}

///|
test "regexp Annex B and syntax errors" {
  check_match("\\400", "", " 0", [0L, 2L])
  check_match("[a-\\d]", "", "-", [0L, 1L])
  assert_true(is_err("[a-\\d]", "u"))
  assert_true(is_err("(?<x>a)(?<x>b)", ""))
  assert_true(is_err("a", "uv"))
  assert_true(is_err("a", "gg"))
}

///|
test "regexp search starts on the pair, sticky does not scan" {
  let r = re(".", "uy")
  let s = @regexp.Scratch::new()
  let caps : Array[Int64] = []
  let text : Array[UInt16] = [(0xD800U).to_uint16(), (0xDC00U).to_uint16()]
  assert_eq(
    r.exec(text[:], 1UL, caps, s, @regexp.STEPS),
    @regexp.Outcome::Match,
  )
  assert_eq(caps[0], 0L)
  assert_eq(caps[1], 2L)
  assert_eq(
    r.exec(text[:], 0xFFFF_FFFF_FFFF_FFFFUL, caps, s, @regexp.STEPS),
    @regexp.Outcome::NoMatch,
  )
  let a = re("a", "y")
  assert_eq(
    a.exec(b"ba", 0UL, caps, s, @regexp.STEPS),
    @regexp.Outcome::NoMatch,
  )
}

///|
test "regexp budget catches backtracking and memoization rescues a regular pattern" {
  let r = re("^(a|aa)+$", "")
  let s = @regexp.Scratch::new()
  let caps : Array[Int64] = []
  let text : Bytes = b"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!"
  assert_eq(r.exec(text, 0UL, caps, s, 100UL), @regexp.Outcome::Budget)
  assert_eq(r.exec(text, 0UL, caps, s, 10000UL), @regexp.Outcome::NoMatch)
}

///|
test "regexp lazy search missing its next byte still tries other alternatives" {
  check_match(
    ".*?ab|x",
    "",
    "yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyx",
    [64L, 65L],
  )
  check_match("[a-c]??ab?", "", "cda", [2L, 3L])
}

///|
test "regexp linear fallback shares suffixes, even deterministic and string choices" {
  let a = Array::make(8001, b'a')
  a[8000] = b'!'
  let bytes = Bytes::from_array(a[:])
  let caps : Array[Int64] = []
  let s = @regexp.Scratch::new()
  let patterns = [
    "(?:aa)+$", "(?:a+)+$", "(?:a+?)+$", "[\\q{aa|aaa}]+$", "^(?:a|aa){1,}(?:a?)*$",
  ]
  for pattern in patterns {
    let r = re(pattern, "v")
    assert_eq(
      r.exec(bytes[:], 0UL, caps, s, 1_000_000UL),
      @regexp.Outcome::NoMatch,
    )
  }
  let b = re("^(a+)\\1+$", "")
  assert_eq(b.exec(bytes[:], 0UL, caps, s, 100000UL), @regexp.Outcome::Budget)
}

///|
test "regexp bounded lazy retries with a later start can reach further" {
  let a = Array::make(4097, b'a')
  a[4096] = b'!'
  let bytes = Bytes::from_array(a[:])
  let r = re("a{0,3}?a!", "")
  let s = @regexp.Scratch::new()
  let caps : Array[Int64] = []
  assert_eq(
    r.exec(bytes[:], 0UL, caps, s, @regexp.STEPS),
    @regexp.Outcome::Match,
  )
  assert_eq(caps[0], 4092L)
  assert_eq(caps[1], 4097L)
}

///|
test "regexp warmed scratch reuses buffers across repeated scans including memo fallback" {
  let a = Array::make(501, b'a')
  a[500] = b'!'
  let bytes = Bytes::from_array(a[:])
  let caps : Array[Int64] = []
  let s = @regexp.Scratch::new()
  let patterns = ["(?:a+)+$", "(?<=a)(?<word>[a-z]+)!", "(a+)(a*)\\1"]
  for pattern in patterns {
    let r = re(pattern, "")
    let expected = r.exec(bytes[:], 0UL, caps, s, @regexp.STEPS)
    assert_eq(r.exec(bytes[:], 0UL, caps, s, @regexp.STEPS), expected)
  }
}

///|
test "regexp names, modifiers and v folding follow the grammar, not engine quirks" {
  assert_true(is_err("(?<n>(?<n>a)|b)", ""))
  let named = re("(?<n>a)|(?<n>b)", "")
  assert_eq(named.group_count, 2U)
  assert_eq(named.group_names.length(), 2)
  assert_eq(named.group_names[0].name, "n")
  assert_eq(named.group_names[1].group, 2U)
  check_match("(?i:^)\\w", "u", "\u{017F}", [])
  check_match("[\\q{a}]", "iv", "A", [0L, 1L])
  check_match("\\B", "u", "a\u{1F603}", [3L, 3L])
}

///|
test "regexp rejects excessive nesting before exhausting the stack" {
  let p = Array::make(4096, '('.to_uint().to_uint16())
  let p_err = try {
    let _ = @regexp.compile(p[:], "")
    false
  } catch {
    @regexp.RegExpError(_) => true
  }
  assert_true(p_err)
  let q = Array::make(4096, '['.to_uint().to_uint16())
  let q_err = try {
    let _ = @regexp.compile(q[:], "v")
    false
  } catch {
    @regexp.RegExpError(_) => true
  }
  assert_true(q_err)
}

///|
test "regexp literal fast path respects sticky offsets and elided groups" {
  check_match("(a){0}b", "", "ab", [1L, 2L, -1L, -1L])
  check_match("(?<skip>x){0}ab", "", "zzab", [2L, 4L, -1L, -1L])
  check_match("abc", "y", "xabc", [])
  check_match("abc", "y", "ab", [])
  check_match("\u{1F603}", "u", "\u{1F603}", [0L, 2L])
}

///|
test "regexp Unicode buffer assertions ignore multiline and consume no characters" {
  for flags in ["um", "vm"] {
    check_match("\\Ax\\z", flags, "x", [0L, 1L])
    check_match("\\Ax", flags, "\nx", [])
    check_match("x\\z", flags, "x\n", [])
    check_match("\\Z", flags, "", [0L, 0L])
    check_match("\\Z", flags, "x\r\n", [1L, 1L])
    check_match("\\Z", flags, "x\n\n", [2L, 2L])
    check_match("x\\r\\Z\\n", flags, "x\r\n", [0L, 3L])
    check_match("(?<=x\\Z).", flags, "x\n", [])
    check_match("(?<=x\\Z)\\s", flags, "x\n", [1L, 2L])
    check_match("x\\Z", flags, "x\ny", [])
    check_match("\\Z|\\z", flags, "\u{1F600}\u{2028}", [2L, 2L])
    assert_true(is_err("[\\A]", flags))
    assert_true(is_err("\\Z?", flags))
  }
  check_match("\\A\\z\\Z", "", "AzZ", [0L, 3L])
}

///|
test "regexp Unicode property escapes: General_Category, Script, Binary, String properties" {
  // General_Category short & long forms
  check_match("\\p{Lu}+", "u", "abABCde", [2L, 5L])
  check_match("\\p{gc=Decimal_Number}+", "u", "x123y", [1L, 4L])
  assert_true(is_err("\\p{General_Category=Greek}", "u"))
  // Script and Script_Extensions
  check_match("\\p{Script=Greek}+", "u", "ab\u{03B1}\u{03B2}\u{03B3}cd", [
    2L, 5L,
  ])
  check_match("\\P{sc=Latin}+", "u", "abc123def", [3L, 6L])
  // Binary properties
  check_match("\\p{ASCII_Hex_Digit}+", "u", "z09afAFg", [1L, 7L])
  check_match("\\p{White_Space}+", "u", "a \t\u{00A0}\u{3000}b", [1L, 5L])
  // Properties of strings (v-mode only, cannot negate)
  check_match("\\p{Emoji_Keycap_Sequence}", "v", "x1\u{FE0F}\u{20E3}y", [
    1L, 4L,
  ])
  check_match("\\p{RGI_Emoji_Flag_Sequence}", "v", "a\u{1F1FA}\u{1F1F8}b", [
    1L, 5L,
  ])
  check_match(
    "\\p{RGI_Emoji_Tag_Sequence}",
    "v",
    "\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}",
    [0L, 14L],
  )
  check_match("\\p{RGI_Emoji_Modifier_Sequence}", "v", "\u{1F44D}\u{1F3FD}", [
    0L, 4L,
  ])
  assert_true(is_err("\\p{RGI_Emoji}", "u"))
  assert_true(is_err("\\P{RGI_Emoji}", "v"))
  assert_true(is_err("[^\\p{Basic_Emoji}]", "v"))
  assert_true(is_err("[^\\q{ab|c}]", "v"))
}

///|
test "regexp v flag set operations, intersection, subtraction, and case folding" {
  check_match("[\\p{ASCII}&&\\p{Decimal_Number}]+", "v", "a42\u{0660}b", [
    1L, 3L,
  ])
  check_match("[[a-z]--[aeiou]]+", "v", "aeibcdfou", [3L, 7L])
  // v+i complement excludes both cases of folded characters
  check_match("[^a]", "iv", "A", [])
  check_match("[^a]", "iv", "a", [])
  check_match("[^a]", "iv", "b", [0L, 1L])
  // v-mode string set intersection and subtraction
  check_match("[\\q{ab|cd|ef}&&\\q{cd|ef|gh}]", "v", "abef", [2L, 4L])
  check_match("[\\q{ab|cd|ef}--\\q{ab|ef}]", "v", "abcd", [2L, 4L])
  // Reserved double punctuators and syntax errors in v mode
  assert_true(is_err("[a&&b--c]", "v"))
  assert_true(is_err("[&&]", "v"))
  assert_true(is_err("[a&&]", "v"))
  assert_true(is_err("[!!]", "v"))
  assert_true(is_err("[a(b]", "v"))
  // Escaped class punctuators in v mode
  check_match("[\\&\\-\\~\\!]+", "v", "x&-~!y", [1L, 5L])
}

///|
test "regexp lookbehind, backreferences, and d indices flag" {
  // Positive and negative lookbehind with variable length and captures
  check_match("(?<=\\d{2,4})foo", "", "a123foo", [4L, 7L])
  check_match("(?<!bar)foo", "", "barfoobazfoo", [9L, 12L])
  // Case-insensitive backreference inside lookbehind
  check_match("(?<=\\1([a-z]+))!", "i", "AbCaBc!", [6L, 7L, 3L, 6L])
  // String trie inside lookbehind
  check_match("(?<=[\\q{abc|bc}])!", "v", "abc!", [3L, 4L])
  // d flag parsed and preserved on Regex.flags
  let r = re("(?<first>a)(b)?(?<last>c)", "dgims")
  assert_true(r.flags.indices)
  assert_true(r.flags.global)
  assert_true(r.flags.ignore_case)
  assert_true(r.flags.multiline)
  assert_true(r.flags.dot_all)
  assert_false(r.flags.unicode)
  assert_false(r.flags.unicode_sets)
  assert_false(r.flags.sticky)
  assert_eq(r.group_count, 3U)
  assert_eq(r.group_names.length(), 2)
  assert_eq(r.group_names[0], @regexp.GroupName::{ name: "first", group: 1U })
  assert_eq(r.group_names[1], @regexp.GroupName::{ name: "last", group: 3U })
  let caps : Array[Int64] = []
  let s = @regexp.Scratch::new()
  assert_eq(r.exec("AC", 0UL, caps, s, @regexp.STEPS), @regexp.Outcome::Match)
  assert_eq(caps, [0L, 2L, 0L, 1L, -1L, -1L, 1L, 2L])
  assert_true(r.weight() >= 512UL)
}

///|
test "regexp Annex B legacy escapes, quantifiable lookahead, and check() API" {
  // Legacy octal escapes, \8, \9, \c fallback, \x fallback, \u fallback
  check_match("\\101", "", "A", [0L, 1L])
  check_match("\\8\\9", "", "89", [0L, 2L])
  check_match("\\c1", "", "\\c1", [0L, 3L])
  check_match("[\\c0]", "", "\u{0010}", [0L, 1L])
  check_match("\\xZ", "", "xZ", [0L, 2L])
  check_match("\\uZ", "", "uZ", [0L, 2L])
  // Quantifiable lookahead in Annex B (non-unicode) vs error in unicode mode
  check_match("(?=a)?b", "", "b", [0L, 1L])
  assert_true(is_err("(?=a)?b", "u"))
  assert_true(is_err("(?<=a)?b", ""))
  // Lone quantifier brackets in Annex B vs error in unicode mode
  check_match("{1,a}]", "", "{1,a}]", [0L, 6L])
  assert_true(is_err("{1,a}", "u"))
  assert_true(is_err("]", "u"))
  // \k literal when no named capture groups in Annex B
  check_match("\\k<foo>", "", "k<foo>", [0L, 6L])
  assert_true(is_err("\\k<foo>", "u"))
  // Pattern modifiers edge cases
  check_match("(?s:.)(?-s:.)", "s", "\n\n", [])
  check_match("(?s:.)(?-s:.)", "s", "\na", [0L, 2L])
  check_match("(?m:^b$)", "", "a\nb\nc", [2L, 3L])
  assert_true(is_err("(?-:a)", ""))
  assert_true(is_err("(?ii:a)", ""))
  assert_true(is_err("(?i-i:a)", ""))
  assert_true(is_err("(?i-m-s:a)", ""))
  // Unicode escapes in capture group names
  check_match("(?<\\u0061\\u{62}>x)\\k<ab>", "", "xx", [0L, 2L, 0L, 1L])
  // check() exact compatibility with internal/parse
  @regexp.check(to_u16("^(a|b)+$")[:], "giu")
  let check_failed = try {
    @regexp.check(to_u16("(unclosed")[:], "")
    false
  } catch {
    @regexp.RegExpError(message~, pos~) =>
      message == "Unterminated group" && pos == 9U
  }
  assert_true(check_failed)
}

///|
test "regexp ReDoS catastrophic backtracking strictly honors step budget" {
  // Exponential backreference pattern cannot be memoized: must return Outcome::Budget
  let r = re("^(a+)+\\1$", "")
  let s = @regexp.Scratch::new()
  let caps : Array[Int64] = []
  let input = b"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!"
  assert_eq(r.exec(input, 0UL, caps, s, 5000UL), @regexp.Outcome::Budget)
  // Zero budget immediately exhausts even on trivial patterns
  let lit = re("abc", "")
  assert_eq(lit.exec(b"abc", 0UL, caps, s, 0UL), @regexp.Outcome::Budget)
  // parse_flags standalone
  let f = @regexp.parse_flags("vgi")
  assert_true(f.unicode_sets && f.global && f.ignore_case && !f.unicode)
  // search() with explicit sticky override
  let non_sticky = re("bc", "")
  assert_eq(
    @regexp.search(non_sticky, b"abc", 0UL, true, caps, s, @regexp.STEPS),
    @regexp.Outcome::NoMatch,
  )
  assert_eq(
    @regexp.search(non_sticky, b"abc", 1UL, true, caps, s, @regexp.STEPS),
    @regexp.Outcome::Match,
  )
  assert_eq(caps, [1L, 3L])
}

///|
test "regexp lone surrogates and non-BMP case folding in u vs non-u mode" {
  let pair : Array[UInt16] = [(0xD800U).to_uint16(), (0xDC00U).to_uint16()]
  let lead_a : Array[UInt16] = [(0xD800U).to_uint16(), 'a'.to_uint().to_uint16()]
  let a_trail : Array[UInt16] = ['a'.to_uint().to_uint16(), (0xDC00U).to_uint16()]
  let caps : Array[Int64] = []
  let s = @regexp.Scratch::new()
  // Lone lead surrogate in u mode must NOT match inside a surrogate pair
  let r_lead_u = re("\\uD800", "u")
  assert_eq(
    r_lead_u.exec(pair[:], 0UL, caps, s, @regexp.STEPS),
    @regexp.Outcome::NoMatch,
  )
  assert_eq(
    r_lead_u.exec(lead_a[:], 0UL, caps, s, @regexp.STEPS),
    @regexp.Outcome::Match,
  )
  assert_eq(caps, [0L, 1L])
  // Lone trail surrogate in u mode must NOT match inside a surrogate pair
  let r_trail_u = re("\\uDC00", "u")
  assert_eq(
    r_trail_u.exec(pair[:], 0UL, caps, s, @regexp.STEPS),
    @regexp.Outcome::NoMatch,
  )
  assert_eq(
    r_trail_u.exec(a_trail[:], 0UL, caps, s, @regexp.STEPS),
    @regexp.Outcome::Match,
  )
  assert_eq(caps, [1L, 2L])
  // Without u flag, surrogate code units match independently
  let r_lead = re("\\uD800", "")
  assert_eq(
    r_lead.exec(pair[:], 0UL, caps, s, @regexp.STEPS),
    @regexp.Outcome::Match,
  )
  assert_eq(caps, [0L, 1L])
  // Dot matches full pair in u mode, single code unit in non-u mode
  let dot_u = re(".", "u")
  assert_eq(
    dot_u.exec(pair[:], 0UL, caps, s, @regexp.STEPS),
    @regexp.Outcome::Match,
  )
  assert_eq(caps, [0L, 2L])
  let dot = re(".", "")
  assert_eq(
    dot.exec(pair[:], 0UL, caps, s, @regexp.STEPS),
    @regexp.Outcome::Match,
  )
  assert_eq(caps, [0L, 1L])
  // Non-BMP case folding: Deseret U+10400 <-> U+10428
  check_match("\\u{10400}", "iu", "\u{10428}", [0L, 2L])
  check_match("\\u{10428}", "iu", "\u{10400}", [0L, 2L])
  // Greek Sigma / final sigma and Micro sign case folding
  check_match("\u{03A3}", "iu", "\u{03C2}", [0L, 1L])
  check_match("\u{03C2}", "iu", "\u{03C3}", [0L, 1L])
  check_match("\u{00B5}", "iu", "\u{039C}", [0L, 1L])
  // Lookbehind over non-BMP code point
  check_match("(?<=\\p{Emoji})x", "u", "\u{1F600}x", [2L, 3L])
}

///|
test "regexp quantifiers, nullable loops, non-ASCII lazy next, and forward backrefs" {
  // Forward backreference is parsed as BackRef (not octal) and cleared on each loop iteration
  check_match("(\\2a|(b))+", "", "baba", [0L, 4L, 3L, 4L, -1L, -1L])
  check_match("(?:(\\2a)|b)+(c)", "", "baac", [0L, 4L, 2L, 3L, 3L, 4L])
  // Nullable loops terminate and restore/clear inner captures per ECMAScript RepeatMatcher
  check_match("(a*)*", "", "aa", [0L, 2L, 0L, 2L])
  check_match("(?:|a)*", "", "a", [0L, 1L])
  check_match("((?:))*", "", "", [0L, 0L, -1L, -1L])
  // Non-ASCII next unit after greedy and lazy Run (exercises wide skip class in plan_run)
  check_match(".*?\u{03B1}", "", "xx\u{03B1}yy\u{03B1}", [0L, 3L])
  check_match(".*\u{03B1}", "", "xx\u{03B1}yy\u{03B1}", [0L, 6L])
  check_match(".*?\u{03B1}", "s", "x\n\u{03B1}z", [0L, 3L])
  // Quantifier bounds errors & edge cases
  check_match("a{0}", "", "b", [0L, 0L])
  check_match("a{0,0}", "", "a", [0L, 0L])
  check_match("a{1,1}", "", "ba", [1L, 2L])
  check_match("a{2,3}?", "", "aaaa", [0L, 2L])
  assert_true(is_err("a{5,3}", ""))
  assert_true(is_err("a{1000000000000,999999999999}", ""))
  // Long literal prefix (> 64 code units)
  let long_pat = StringBuilder()
  for _ in 0..<80 {
    long_pat.write_char('a')
  }
  long_pat.write_char('b')
  let lp = long_pat.to_string()
  check_match(lp, "", "zz" + lp + "zz", [2L, 83L])
}

///|
test "regexp deep valid nesting up to MAX_DEPTH compiles and executes without stack overflow" {
  // 450 nested capture groups with quantifiers exercises both parse() and generate() recursion
  let pat = StringBuilder()
  for _ in 0..<450 {
    pat.write_string("(?:")
  }
  pat.write_string("ab")
  for _ in 0..<450 {
    pat.write_string(")+")
  }
  let r = re(pat.to_string(), "")
  let caps : Array[Int64] = []
  let s = @regexp.Scratch::new()
  assert_eq(
    r.exec(b"xxababxx", 0UL, caps, s, @regexp.STEPS),
    @regexp.Outcome::Match,
  )
  assert_eq(caps, [2L, 6L])
  // 505 nested groups cleanly refused with RegExpError
  let too_deep = StringBuilder()
  for _ in 0..<505 {
    too_deep.write_char('(')
  }
  assert_true(is_err(too_deep.to_string(), ""))
}
