///|
test "normal forms, canonical blocking and Hangul (upstream normalize_tests)" {
  assert_eq(@moonjs_unorm.nfc("a\u{0301}각"), "á각")
  assert_eq(@moonjs_unorm.nfd("각"), "각")
  assert_eq(@moonjs_unorm.nfkd("ﬁ¾"), "fi3⁄4")
  assert_eq(@moonjs_unorm.nfkc("Ａﬂ"), "Afl")
  assert_eq(@moonjs_unorm.nfc("a\u{0305}\u{0301}"), "a\u{0305}\u{0301}")
}

///|
test "stable ordering for long nonstarter runs (counting sort path)" {
  let sb = StringBuilder(capacity=2000)
  let want_sb = StringBuilder(capacity=2000)
  for _ in 0..<1000 {
    sb.write_string("\u{0302}\u{0327}")
    want_sb.write_char('\u{0327}')
  }
  for _ in 0..<1000 {
    want_sb.write_char('\u{0302}')
  }
  assert_eq(@moonjs_unorm.nfd(sb.to_string()), want_sb.to_string())
}

///|
test "case mapping uses context in the original text (upstream normalize_tests)" {
  assert_eq(
    @moonjs_unorm.lower("ΟΣ ΟΣ\u{0301}Α Σ"),
    "ος οσ\u{0301}α σ",
  )
  assert_eq(@moonjs_unorm.upper("Straße ﬂ"), "STRASSE FL")
  assert_eq(@moonjs_unorm.title("ß", ""), "Ss")
  assert_eq(@moonjs_unorm.lower("İ"), "i\u{0307}")
  assert_eq(
    @moonjs_unorm.lower_locale("II\u{0327}\u{0307}İ", "tr-TR"),
    "ıi\u{0327}i",
  )
  assert_eq(@moonjs_unorm.upper_locale("i", "AZ"), "İ")
  assert_eq(
    @moonjs_unorm.lower_locale("ÌJ\u{0301}", "lt"),
    "i\u{0307}\u{0300}j\u{0307}\u{0301}",
  )
  assert_eq(
    @moonjs_unorm.upper_locale("i\u{0307}\u{0301}", "lt"),
    "I\u{0301}",
  )
  let greek_cases : ReadOnlyArray[(String, String)] = [
    ("άνθρωπος", "ΑΝΘΡΩΠΟΣ"),
    ("μάιος", "ΜΑΪΟΣ"),
    ("ή αυτό ή", "Ή ΑΥΤΟ Ή"),
    ("ήμουν", "ΗΜΟΥΝ"),
    ("ΐ ΰ ϊ ϋ ά έ ί ό ύ ώ", "Ϊ Ϋ Ϊ Ϋ Α Ε Ι Ο Υ Ω"),
    ("ρωμαίικα", "ΡΩΜΑΙΪΚΑ"),
    ("ἄνθρωπος ᾳ ᾠδή", "ΑΝΘΡΩΠΟΣ ΑΙ ΩΙΔΗ"),
    ("άυλος", "ΑΫΛΟΣ"),
    ("«ή»", "«Ή»"),
    ("café ß", "CAFÉ SS"),
  ]
  for i in 0..<greek_cases.length() {
    let (from, to) = greek_cases[i]
    assert_eq(@moonjs_unorm.upper_locale(from, "el-GR"), to)
  }
  assert_eq(@moonjs_unorm.case_fold("Σςß"), "σσss")
  assert_eq(@moonjs_unorm.case_fold_turkic("Iİ"), "ıi")
}

///|
test "identifier properties are not ECMAScript additions (upstream properties_tests)" {
  assert_true(@moonjs_unorm.id_start(0x03B2U))
  assert_true(@moonjs_unorm.id_start(0x10400U))
  assert_false(@moonjs_unorm.id_start(95U)) // '_'
  assert_true(@moonjs_unorm.id_continue(95U))
  assert_false(@moonjs_unorm.id_continue(36U)) // '$'
  assert_true(@moonjs_unorm.id_continue(0x0300U))
  assert_false(@moonjs_unorm.id_continue(0x110000U))
}

///|
test "differential normalization vectors verified against blood-browser v0.1.1 oracle" {
  // Each tuple: (input, NFC, NFD, NFKC, NFKD) from .upstream/bin/blood-browser eval
  let vectors : ReadOnlyArray[(String, String, String, String, String)] = [
    ("", "", "", "", ""),
    (
      "hello ASCII 123", "hello ASCII 123", "hello ASCII 123", "hello ASCII 123",
      "hello ASCII 123",
    ),
    ("a\u{0301}", "\u{00e1}", "a\u{0301}", "\u{00e1}", "a\u{0301}"),
    ("\u{00e1}", "\u{00e1}", "a\u{0301}", "\u{00e1}", "a\u{0301}"),
    ("\u{00c5}", "\u{00c5}", "A\u{030a}", "\u{00c5}", "A\u{030a}"),
    ("\u{212b}", "\u{00c5}", "A\u{030a}", "\u{00c5}", "A\u{030a}"),
    ("A\u{030a}", "\u{00c5}", "A\u{030a}", "\u{00c5}", "A\u{030a}"),
    (
      "\u{00e9}\u{0323}", "\u{1eb9}\u{0301}", "e\u{0323}\u{0301}", "\u{1eb9}\u{0301}",
      "e\u{0323}\u{0301}",
    ),
    (
      "e\u{0323}\u{0301}", "\u{1eb9}\u{0301}", "e\u{0323}\u{0301}", "\u{1eb9}\u{0301}",
      "e\u{0323}\u{0301}",
    ),
    (
      "e\u{0301}\u{0323}", "\u{1eb9}\u{0301}", "e\u{0323}\u{0301}", "\u{1eb9}\u{0301}",
      "e\u{0323}\u{0301}",
    ),
    (
      "a\u{0305}\u{0301}", "a\u{0305}\u{0301}", "a\u{0305}\u{0301}", "a\u{0305}\u{0301}",
      "a\u{0305}\u{0301}",
    ),
    (
      "\u{ac01}", "\u{ac01}", "\u{1100}\u{1161}\u{11a8}", "\u{ac01}", "\u{1100}\u{1161}\u{11a8}",
    ),
    (
      "\u{1100}\u{1161}\u{11a8}", "\u{ac01}", "\u{1100}\u{1161}\u{11a8}", "\u{ac01}",
      "\u{1100}\u{1161}\u{11a8}",
    ),
    (
      "\u{1100}\u{1161}", "\u{ac00}", "\u{1100}\u{1161}", "\u{ac00}", "\u{1100}\u{1161}",
    ),
    (
      "\u{ac00}\u{11a8}", "\u{ac01}", "\u{1100}\u{1161}\u{11a8}", "\u{ac01}", "\u{1100}\u{1161}\u{11a8}",
    ),
    (
      "\u{d7a3}", "\u{d7a3}", "\u{1112}\u{1175}\u{11c2}", "\u{d7a3}", "\u{1112}\u{1175}\u{11c2}",
    ),
    (
      "\u{fb01}\u{00be}", "\u{fb01}\u{00be}", "\u{fb01}\u{00be}", "fi3\u{2044}4",
      "fi3\u{2044}4",
    ),
    ("\u{ff21}\u{fb02}", "\u{ff21}\u{fb02}", "\u{ff21}\u{fb02}", "Afl", "Afl"),
    (
      "\u{00b2}\u{2074}\u{00bc}", "\u{00b2}\u{2074}\u{00bc}", "\u{00b2}\u{2074}\u{00bc}",
      "241\u{2044}4", "241\u{2044}4",
    ),
    (
      "\u{1e9b}\u{0323}", "\u{1e9b}\u{0323}", "\u{017f}\u{0323}\u{0307}", "\u{1e69}",
      "s\u{0323}\u{0307}",
    ),
    ("\u{03d3}", "\u{03d3}", "\u{03d2}\u{0301}", "\u{038e}", "\u{03a5}\u{0301}"),
    ("\u{03d4}", "\u{03d4}", "\u{03d2}\u{0308}", "\u{03ab}", "\u{03a5}\u{0308}"),
    (
      "\u{1f82}", "\u{1f82}", "\u{03b1}\u{0313}\u{0300}\u{0345}", "\u{1f82}", "\u{03b1}\u{0313}\u{0300}\u{0345}",
    ),
    (
      "\u{1f00}\u{0300}\u{0345}", "\u{1f82}", "\u{03b1}\u{0313}\u{0300}\u{0345}",
      "\u{1f82}", "\u{03b1}\u{0313}\u{0300}\u{0345}",
    ),
    (
      "\u{0f73}", "\u{0f71}\u{0f72}", "\u{0f71}\u{0f72}", "\u{0f71}\u{0f72}", "\u{0f71}\u{0f72}",
    ),
    (
      "\u{0f75}", "\u{0f71}\u{0f74}", "\u{0f71}\u{0f74}", "\u{0f71}\u{0f74}", "\u{0f71}\u{0f74}",
    ),
    (
      "\u{2adc}", "\u{2add}\u{0338}", "\u{2add}\u{0338}", "\u{2add}\u{0338}", "\u{2add}\u{0338}",
    ),
    // Non-BMP composition pairs (comp_high)
    (
      "\u{11099}\u{110ba}", "\u{1109a}", "\u{11099}\u{110ba}", "\u{1109a}", "\u{11099}\u{110ba}",
    ),
    (
      "\u{11347}\u{1133e}", "\u{1134b}", "\u{11347}\u{1133e}", "\u{1134b}", "\u{11347}\u{1133e}",
    ),
    // Non-BMP Musical Symbols canonical decomposition (surrogate pairs in DECOMP)
    (
      "\u{1d15e}", "\u{1d157}\u{1d165}", "\u{1d157}\u{1d165}", "\u{1d157}\u{1d165}",
      "\u{1d157}\u{1d165}",
    ),
    (
      "\u{1d160}", "\u{1d158}\u{1d165}\u{1d16e}", "\u{1d158}\u{1d165}\u{1d16e}",
      "\u{1d158}\u{1d165}\u{1d16e}", "\u{1d158}\u{1d165}\u{1d16e}",
    ),
    (
      "c\u{0327}\u{0301}", "\u{1e09}", "c\u{0327}\u{0301}", "\u{1e09}", "c\u{0327}\u{0301}",
    ),
    (
      "o\u{031b}\u{0323}", "\u{1ee3}", "o\u{031b}\u{0323}", "\u{1ee3}", "o\u{031b}\u{0323}",
    ),
    (
      "\u{1ee3}", "\u{1ee3}", "o\u{031b}\u{0323}", "\u{1ee3}", "o\u{031b}\u{0323}",
    ),
    ("\u{01c4}", "\u{01c4}", "\u{01c4}", "D\u{017d}", "DZ\u{030c}"),
    ("\u{01c5}", "\u{01c5}", "\u{01c5}", "D\u{017e}", "Dz\u{030c}"),
    ("\u{01c6}", "\u{01c6}", "\u{01c6}", "d\u{017e}", "dz\u{030c}"),
  ]
  for i in 0..<vectors.length() {
    let (inp, want_nfc, want_nfd, want_nfkc, want_nfkd) = vectors[i]
    let got_nfc = @moonjs_unorm.nfc(inp)
    let got_nfd = @moonjs_unorm.nfd(inp)
    let got_nfkc = @moonjs_unorm.nfkc(inp)
    let got_nfkd = @moonjs_unorm.nfkd(inp)
    assert_eq(got_nfc, want_nfc)
    assert_eq(got_nfd, want_nfd)
    assert_eq(got_nfkc, want_nfkc)
    assert_eq(got_nfkd, want_nfkd)
    // Idempotence checks
    assert_eq(@moonjs_unorm.nfc(got_nfc), got_nfc)
    assert_eq(@moonjs_unorm.nfd(got_nfd), got_nfd)
    assert_eq(@moonjs_unorm.nfkc(got_nfkc), got_nfkc)
    assert_eq(@moonjs_unorm.nfkd(got_nfkd), got_nfkd)
  }
}

///|
test "differential casing vectors verified against blood-browser v0.1.1 oracle" {
  // Each tuple: (input, locale, lower, upper) from .upstream/bin/blood-browser eval
  let vectors : ReadOnlyArray[(String, String, String, String)] = [
    ("", "", "", ""),
    ("Hello World 123!", "", "hello world 123!", "HELLO WORLD 123!"),
    (
      "ΟΣ ΟΣ\u{0301}Α Σ", "", "ος οσ\u{0301}α σ", "ΟΣ ΟΣ\u{0301}Α Σ",
    ),
    ("ΟΣ'", "", "ος'", "ΟΣ'"),
    ("Σ", "", "σ", "Σ"),
    ("Α\u{0301}Σ", "", "α\u{0301}ς", "Α\u{0301}Σ"),
    ("Straße \u{fb02}", "", "straße \u{fb02}", "STRASSE FL"),
    ("\u{0130}", "", "i\u{0307}", "\u{0130}"),
    (
      "\u{0130}I\u{0307}i\u{0131}", "tr", "iii\u{0131}", "\u{0130}I\u{0307}\u{0130}I",
    ),
    (
      "II\u{0327}\u{0307}\u{0130}", "tr-TR", "\u{0131}i\u{0327}i", "II\u{0327}\u{0307}\u{0130}",
    ),
    ("iI\u{0130}\u{0131}", "az", "i\u{0131}i\u{0131}", "\u{0130}I\u{0130}I"),
    (
      "\u{00cc}\u{00cd}\u{0128}I\u{0301}J\u{0301}\u{012e}\u{0300}", "lt", "i\u{0307}\u{0300}i\u{0307}\u{0301}i\u{0307}\u{0303}i\u{0307}\u{0301}j\u{0307}\u{0301}\u{012f}\u{0307}\u{0300}",
      "\u{00cc}\u{00cd}\u{0128}I\u{0301}J\u{0301}\u{012e}\u{0300}",
    ),
    (
      "i\u{0307}\u{0301}j\u{0307}\u{0300}", "lt-LT", "i\u{0307}\u{0301}j\u{0307}\u{0300}",
      "I\u{0301}J\u{0300}",
    ),
    ("άνθρωπος", "el-GR", "άνθρωπος", "ΑΝΘΡΩΠΟΣ"),
    ("μάιος", "el", "μάιος", "ΜΑΪΟΣ"),
    ("ή αυτό ή", "el", "ή αυτό ή", "Ή ΑΥΤΟ Ή"),
    ("ήμουν", "el", "ήμουν", "ΗΜΟΥΝ"),
    (
      "ΐ ΰ ϊ ϋ ά έ ί ό ύ ώ", "el", "ΐ ΰ ϊ ϋ ά έ ί ό ύ ώ", "Ϊ Ϋ Ϊ Ϋ Α Ε Ι Ο Υ Ω",
    ),
    ("ρωμαίικα", "el", "ρωμαίικα", "ΡΩΜΑΙΪΚΑ"),
    (
      "ἄνθρωπος ᾳ ᾠδή", "el", "ἄνθρωπος ᾳ ᾠδή", "ΑΝΘΡΩΠΟΣ ΑΙ ΩΙΔΗ",
    ),
    ("άυλος", "el", "άυλος", "ΑΫΛΟΣ"),
    ("«ή»", "el", "«ή»", "«Ή»"),
    ("café ß", "el", "café ß", "CAFÉ SS"),
    ("\u{10400}\u{10428}", "", "\u{10428}\u{10428}", "\u{10400}\u{10400}"),
    (
      "\u{01c4}\u{01c5}\u{01c6}\u{01f1}\u{01f2}\u{01f3}", "", "\u{01c6}\u{01c6}\u{01c6}\u{01f3}\u{01f3}\u{01f3}",
      "\u{01c4}\u{01c4}\u{01c4}\u{01f1}\u{01f1}\u{01f1}",
    ),
    (
      "\u{fb00}\u{fb01}\u{fb02}\u{fb03}\u{fb04}\u{fb05}\u{fb06}", "", "\u{fb00}\u{fb01}\u{fb02}\u{fb03}\u{fb04}\u{fb05}\u{fb06}",
      "FFFIFLFFIFFLSTST",
    ),
    (
      "\u{0587}\u{1e9e}\u{0390}\u{03b0}", "", "\u{0587}\u{00df}\u{0390}\u{03b0}",
      "\u{0535}\u{0552}\u{1e9e}\u{0399}\u{0308}\u{0301}\u{03a5}\u{0308}\u{0301}",
    ),
  ]
  for i in 0..<vectors.length() {
    let (inp, loc, want_lo, want_hi) = vectors[i]
    if loc == "" {
      assert_eq(@moonjs_unorm.lower(inp), want_lo)
      assert_eq(@moonjs_unorm.upper(inp), want_hi)
    } else {
      assert_eq(@moonjs_unorm.lower_locale(inp, loc), want_lo)
      assert_eq(@moonjs_unorm.upper_locale(inp, loc), want_hi)
    }
  }
}

///|
test "case_language, upper_in, lower_in, title_in, and title mapping" {
  assert_eq(@moonjs_unorm.case_language(""), b'\x00')
  assert_eq(@moonjs_unorm.case_language("en"), b'\x00')
  assert_eq(@moonjs_unorm.case_language("en-US"), b'\x00')
  assert_eq(@moonjs_unorm.case_language("tr"), b'\x01')
  assert_eq(@moonjs_unorm.case_language("TR-tr"), b'\x01')
  assert_eq(@moonjs_unorm.case_language("az"), b'\x01')
  assert_eq(@moonjs_unorm.case_language("AZ-Cyrl"), b'\x01')
  assert_eq(@moonjs_unorm.case_language("lt"), b'\x02')
  assert_eq(@moonjs_unorm.case_language("LT-lt"), b'\x02')
  assert_eq(@moonjs_unorm.case_language("el"), b'\x03')
  assert_eq(@moonjs_unorm.case_language("EL-gr"), b'\x03')
  // Non-matching prefixes with length > 2 and no hyphen
  assert_eq(@moonjs_unorm.case_language("trX"), b'\x00')
  assert_eq(@moonjs_unorm.case_language("elx"), b'\x00')
  assert_eq(@moonjs_unorm.case_language("a"), b'\x00')
  // *_in functions
  assert_eq(@moonjs_unorm.upper_in("i", b'\x01'), "İ")
  assert_eq(@moonjs_unorm.lower_in("I", b'\x01'), "ı")
  assert_eq(@moonjs_unorm.title_in("i", b'\x01'), "İ")
  assert_eq(@moonjs_unorm.upper_in("μάιος", b'\x03'), "ΜΑΪΟΣ")
  assert_eq(@moonjs_unorm.title("ǆ", ""), "ǅ")
  assert_eq(@moonjs_unorm.title("ﬁ", ""), "Fi")
  assert_eq(@moonjs_unorm.title("i\u{0307}\u{0301}", "lt"), "I\u{0301}")
}

///|
test "simple_fold and full/Turkic case folding" {
  // Simple fold: 1-to-1 mappings (used by JS RegExp /i)
  assert_eq(@moonjs_unorm.simple_fold(0x41U), 0x61U) // 'A' -> 'a'
  assert_eq(@moonjs_unorm.simple_fold(0x017FU), 0x73U) // long s 'ſ' -> 's'
  assert_eq(@moonjs_unorm.simple_fold(0x212AU), 0x6BU) // Kelvin 'K' -> 'k'
  assert_eq(@moonjs_unorm.simple_fold(0x00B5U), 0x03BCU) // micro sign 'µ' -> 'μ'
  assert_eq(@moonjs_unorm.simple_fold(0x00DFU), 0x00DFU) // 'ß' has no simple 1-to-1 fold
  assert_eq(@moonjs_unorm.simple_fold(0x1E9EU), 0x00DFU) // 'ẞ' simple folds to 'ß'
  assert_eq(@moonjs_unorm.simple_fold(0x10400U), 0x10428U) // Deseret capital -> small
  assert_eq(@moonjs_unorm.simple_fold(0x110000U), 0x110000U) // Out of range unchanged
  // Full case fold vs Turkic case fold
  assert_eq(@moonjs_unorm.case_fold("ẞßſK"), "sssssk")
  assert_eq(@moonjs_unorm.case_fold("İI"), "i\u{0307}i")
  assert_eq(@moonjs_unorm.case_fold_turkic("İI"), "iı")
  assert_eq(@moonjs_unorm.case_fold_turkic("iı"), "iı")
}

///|
test "properties: is_cased, is_letter_or_number, combining_class, boundaries" {
  // is_cased
  assert_true(@moonjs_unorm.is_cased(0x41U)) // 'A'
  assert_true(@moonjs_unorm.is_cased(0x61U)) // 'a'
  assert_true(@moonjs_unorm.is_cased(0x03A3U)) // 'Σ'
  assert_true(@moonjs_unorm.is_cased(0x10400U)) // Deseret capital
  assert_false(@moonjs_unorm.is_cased(0x30U)) // '0'
  assert_false(@moonjs_unorm.is_cased(0x4E2DU)) // '中'
  assert_false(@moonjs_unorm.is_cased(0xE1000U)) // out of flags table
  assert_false(@moonjs_unorm.is_cased(0xFFFF_FFFFU))
  // is_letter_or_number
  assert_true(@moonjs_unorm.is_letter_or_number(0x41U)) // 'A'
  assert_true(@moonjs_unorm.is_letter_or_number(0x30U)) // '0'
  assert_true(@moonjs_unorm.is_letter_or_number(0x4E2DU)) // '中'
  assert_false(@moonjs_unorm.is_letter_or_number(0x20U)) // ' '
  assert_false(@moonjs_unorm.is_letter_or_number(0x2DU)) // '-'
  // combining_class
  assert_eq(@moonjs_unorm.combining_class(0x41U), b'\x00') // starter
  assert_eq(@moonjs_unorm.combining_class(0x0301U), b'\xE6') // combining acute = 230
  assert_eq(@moonjs_unorm.combining_class(0x0327U), b'\xCA') // combining cedilla = 202
  assert_eq(@moonjs_unorm.combining_class(0x0323U), b'\xDC') // combining dot below = 220
  assert_eq(@moonjs_unorm.combining_class(0x0338U), b'\x01') // combining long solidus overlay = 1
  assert_eq(@moonjs_unorm.combining_class(0x30000U), b'\x00') // out of norm table
  assert_eq(@moonjs_unorm.combining_class(0xFFFF_FFFFU), b'\x00')
}

///|
test "combining mark run <= 24 (insertion sort) and > 24 (counting sort) agree" {
  // 10 pairs -> 20 marks (<= 24 insertion sort path)
  let short_in = StringBuilder()
  let short_want = StringBuilder()
  short_in.write_char('a')
  short_want.write_char('a')
  for _ in 0..<10 {
    short_in.write_string("\u{0301}\u{0323}") // cc 230 then cc 220
    short_want.write_char('\u{0323}')
  }
  for _ in 0..<10 {
    short_want.write_char('\u{0301}')
  }
  assert_eq(@moonjs_unorm.nfd(short_in.to_string()), short_want.to_string())
  // 20 pairs -> 40 marks (> 24 counting sort path)
  let long_in = StringBuilder()
  let long_want = StringBuilder()
  long_in.write_char('a')
  long_want.write_char('a')
  for _ in 0..<20 {
    long_in.write_string("\u{0301}\u{0323}")
    long_want.write_char('\u{0323}')
  }
  for _ in 0..<20 {
    long_want.write_char('\u{0301}')
  }
  assert_eq(@moonjs_unorm.nfd(long_in.to_string()), long_want.to_string())
}

///|
test "all 104 SpecialCasing code points match blood-browser v0.1.1 oracle" {
  let rows : ReadOnlyArray[(UInt32, String, String)] = [
    (0x00DFU, "\u{00df}", "SS"),
    (0x0130U, "i\u{0307}", "\u{0130}"),
    (0x0149U, "\u{0149}", "\u{02bc}N"),
    (0x01F0U, "\u{01f0}", "J\u{030c}"),
    (0x0390U, "\u{0390}", "\u{0399}\u{0308}\u{0301}"),
    (0x03B0U, "\u{03b0}", "\u{03a5}\u{0308}\u{0301}"),
    (0x0587U, "\u{0587}", "\u{0535}\u{0552}"),
    (0x1E96U, "\u{1e96}", "H\u{0331}"),
    (0x1E97U, "\u{1e97}", "T\u{0308}"),
    (0x1E98U, "\u{1e98}", "W\u{030a}"),
    (0x1E99U, "\u{1e99}", "Y\u{030a}"),
    (0x1E9AU, "\u{1e9a}", "A\u{02be}"),
    (0x1E9EU, "\u{00df}", "\u{1e9e}"),
    (0x1F50U, "\u{1f50}", "\u{03a5}\u{0313}"),
    (0x1F52U, "\u{1f52}", "\u{03a5}\u{0313}\u{0300}"),
    (0x1F54U, "\u{1f54}", "\u{03a5}\u{0313}\u{0301}"),
    (0x1F56U, "\u{1f56}", "\u{03a5}\u{0313}\u{0342}"),
    (0x1F80U, "\u{1f80}", "\u{1f08}\u{0399}"),
    (0x1F81U, "\u{1f81}", "\u{1f09}\u{0399}"),
    (0x1F82U, "\u{1f82}", "\u{1f0a}\u{0399}"),
    (0x1F83U, "\u{1f83}", "\u{1f0b}\u{0399}"),
    (0x1F84U, "\u{1f84}", "\u{1f0c}\u{0399}"),
    (0x1F85U, "\u{1f85}", "\u{1f0d}\u{0399}"),
    (0x1F86U, "\u{1f86}", "\u{1f0e}\u{0399}"),
    (0x1F87U, "\u{1f87}", "\u{1f0f}\u{0399}"),
    (0x1F88U, "\u{1f80}", "\u{1f08}\u{0399}"),
    (0x1F89U, "\u{1f81}", "\u{1f09}\u{0399}"),
    (0x1F8AU, "\u{1f82}", "\u{1f0a}\u{0399}"),
    (0x1F8BU, "\u{1f83}", "\u{1f0b}\u{0399}"),
    (0x1F8CU, "\u{1f84}", "\u{1f0c}\u{0399}"),
    (0x1F8DU, "\u{1f85}", "\u{1f0d}\u{0399}"),
    (0x1F8EU, "\u{1f86}", "\u{1f0e}\u{0399}"),
    (0x1F8FU, "\u{1f87}", "\u{1f0f}\u{0399}"),
    (0x1F90U, "\u{1f90}", "\u{1f28}\u{0399}"),
    (0x1F91U, "\u{1f91}", "\u{1f29}\u{0399}"),
    (0x1F92U, "\u{1f92}", "\u{1f2a}\u{0399}"),
    (0x1F93U, "\u{1f93}", "\u{1f2b}\u{0399}"),
    (0x1F94U, "\u{1f94}", "\u{1f2c}\u{0399}"),
    (0x1F95U, "\u{1f95}", "\u{1f2d}\u{0399}"),
    (0x1F96U, "\u{1f96}", "\u{1f2e}\u{0399}"),
    (0x1F97U, "\u{1f97}", "\u{1f2f}\u{0399}"),
    (0x1F98U, "\u{1f90}", "\u{1f28}\u{0399}"),
    (0x1F99U, "\u{1f91}", "\u{1f29}\u{0399}"),
    (0x1F9AU, "\u{1f92}", "\u{1f2a}\u{0399}"),
    (0x1F9BU, "\u{1f93}", "\u{1f2b}\u{0399}"),
    (0x1F9CU, "\u{1f94}", "\u{1f2c}\u{0399}"),
    (0x1F9DU, "\u{1f95}", "\u{1f2d}\u{0399}"),
    (0x1F9EU, "\u{1f96}", "\u{1f2e}\u{0399}"),
    (0x1F9FU, "\u{1f97}", "\u{1f2f}\u{0399}"),
    (0x1FA0U, "\u{1fa0}", "\u{1f68}\u{0399}"),
    (0x1FA1U, "\u{1fa1}", "\u{1f69}\u{0399}"),
    (0x1FA2U, "\u{1fa2}", "\u{1f6a}\u{0399}"),
    (0x1FA3U, "\u{1fa3}", "\u{1f6b}\u{0399}"),
    (0x1FA4U, "\u{1fa4}", "\u{1f6c}\u{0399}"),
    (0x1FA5U, "\u{1fa5}", "\u{1f6d}\u{0399}"),
    (0x1FA6U, "\u{1fa6}", "\u{1f6e}\u{0399}"),
    (0x1FA7U, "\u{1fa7}", "\u{1f6f}\u{0399}"),
    (0x1FA8U, "\u{1fa0}", "\u{1f68}\u{0399}"),
    (0x1FA9U, "\u{1fa1}", "\u{1f69}\u{0399}"),
    (0x1FAAU, "\u{1fa2}", "\u{1f6a}\u{0399}"),
    (0x1FABU, "\u{1fa3}", "\u{1f6b}\u{0399}"),
    (0x1FACU, "\u{1fa4}", "\u{1f6c}\u{0399}"),
    (0x1FADU, "\u{1fa5}", "\u{1f6d}\u{0399}"),
    (0x1FAEU, "\u{1fa6}", "\u{1f6e}\u{0399}"),
    (0x1FAFU, "\u{1fa7}", "\u{1f6f}\u{0399}"),
    (0x1FB2U, "\u{1fb2}", "\u{1fba}\u{0399}"),
    (0x1FB3U, "\u{1fb3}", "\u{0391}\u{0399}"),
    (0x1FB4U, "\u{1fb4}", "\u{0386}\u{0399}"),
    (0x1FB6U, "\u{1fb6}", "\u{0391}\u{0342}"),
    (0x1FB7U, "\u{1fb7}", "\u{0391}\u{0342}\u{0399}"),
    (0x1FBCU, "\u{1fb3}", "\u{0391}\u{0399}"),
    (0x1FC2U, "\u{1fc2}", "\u{1fca}\u{0399}"),
    (0x1FC3U, "\u{1fc3}", "\u{0397}\u{0399}"),
    (0x1FC4U, "\u{1fc4}", "\u{0389}\u{0399}"),
    (0x1FC6U, "\u{1fc6}", "\u{0397}\u{0342}"),
    (0x1FC7U, "\u{1fc7}", "\u{0397}\u{0342}\u{0399}"),
    (0x1FCCU, "\u{1fc3}", "\u{0397}\u{0399}"),
    (0x1FD2U, "\u{1fd2}", "\u{0399}\u{0308}\u{0300}"),
    (0x1FD3U, "\u{1fd3}", "\u{0399}\u{0308}\u{0301}"),
    (0x1FD6U, "\u{1fd6}", "\u{0399}\u{0342}"),
    (0x1FD7U, "\u{1fd7}", "\u{0399}\u{0308}\u{0342}"),
    (0x1FE2U, "\u{1fe2}", "\u{03a5}\u{0308}\u{0300}"),
    (0x1FE3U, "\u{1fe3}", "\u{03a5}\u{0308}\u{0301}"),
    (0x1FE4U, "\u{1fe4}", "\u{03a1}\u{0313}"),
    (0x1FE6U, "\u{1fe6}", "\u{03a5}\u{0342}"),
    (0x1FE7U, "\u{1fe7}", "\u{03a5}\u{0308}\u{0342}"),
    (0x1FF2U, "\u{1ff2}", "\u{1ffa}\u{0399}"),
    (0x1FF3U, "\u{1ff3}", "\u{03a9}\u{0399}"),
    (0x1FF4U, "\u{1ff4}", "\u{038f}\u{0399}"),
    (0x1FF6U, "\u{1ff6}", "\u{03a9}\u{0342}"),
    (0x1FF7U, "\u{1ff7}", "\u{03a9}\u{0342}\u{0399}"),
    (0x1FFCU, "\u{1ff3}", "\u{03a9}\u{0399}"),
    (0xFB00U, "\u{fb00}", "FF"),
    (0xFB01U, "\u{fb01}", "FI"),
    (0xFB02U, "\u{fb02}", "FL"),
    (0xFB03U, "\u{fb03}", "FFI"),
    (0xFB04U, "\u{fb04}", "FFL"),
    (0xFB05U, "\u{fb05}", "ST"),
    (0xFB06U, "\u{fb06}", "ST"),
    (0xFB13U, "\u{fb13}", "\u{0544}\u{0546}"),
    (0xFB14U, "\u{fb14}", "\u{0544}\u{0535}"),
    (0xFB15U, "\u{fb15}", "\u{0544}\u{053b}"),
    (0xFB16U, "\u{fb16}", "\u{054e}\u{0546}"),
    (0xFB17U, "\u{fb17}", "\u{0544}\u{053d}"),
  ]
  for i in 0..<rows.length() {
    let (cp, want_lo, want_hi) = rows[i]
    let sb = StringBuilder()
    sb.write_char(cp.reinterpret_as_int().unsafe_to_char())
    let s = sb.to_string()
    assert_eq(@moonjs_unorm.lower(s), want_lo)
    assert_eq(@moonjs_unorm.upper(s), want_hi)
  }
}
