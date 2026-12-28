// Unicode default and language-sensitive case mapping (SpecialCasing and CaseFolding).
// Ported from .upstream/blood-browser/pkg/unorm/case.blood.

///|
pub fn lower(s : String) -> String {
  lower_locale(s, "")
}

///|
pub fn upper(s : String) -> String {
  upper_locale(s, "")
}

///|
pub fn lower_locale(s : String, lang : String) -> String {
  map_case(s[:], 0, locale(lang))
}

///|
pub fn upper_locale(s : String, lang : String) -> String {
  upper_in(s, case_language(lang))
}

///|
/// Full title mapping of the supplied initial (not lowercasing the rest of a word).
/// Call with the first typographic letter from each word for CSS capitalize.
pub fn title(s : String, lang : String) -> String {
  map_case(s[:], 2, locale(lang))
}

///|
/// The languages with case rules of their own as a small number, 0 for all others.
/// 0 = default, 1 = tr/az, 2 = lt, 3 = el.
pub fn case_language(lang : String) -> Byte {
  if lang.length() >= 2 &&
    (lang[0].to_int() | 32) == 'e'.to_int() &&
    (lang[1].to_int() | 32) == 'l'.to_int() &&
    (lang.length() == 2 || lang[2].to_int() == '-'.to_int()) {
    b'\x03'
  } else {
    locale(lang)
  }
}

///|
pub fn upper_in(s : String, language : Byte) -> String {
  if language == b'\x03' {
    greek_upper(s)
  } else {
    map_case(s[:], 1, language)
  }
}

///|
pub fn lower_in(s : String, language : Byte) -> String {
  map_case(s[:], 0, language)
}

///|
pub fn title_in(s : String, language : Byte) -> String {
  map_case(s[:], 2, language)
}

///|
pub fn case_fold(s : String) -> String {
  map_case(s[:], 3, b'\x00')
}

///|
pub fn case_fold_turkic(s : String) -> String {
  map_case(s[:], 3, b'\x01')
}

///|
pub fn simple_fold(c : UInt32) -> UInt32 {
  c + case_rec[case_of(c) * 5 + 3]
}

///|
fn locale(lang : String) -> Byte {
  if lang.length() < 2 ||
    (lang.length() > 2 && lang[2].to_int() != '-'.to_int()) {
    return b'\x00'
  }
  let a = lang[0].to_int() | 32
  let b = lang[1].to_int() | 32
  if (a == 't'.to_int() && b == 'r'.to_int()) ||
    (a == 'a'.to_int() && b == 'z'.to_int()) {
    return b'\x01'
  }
  if a == 'l'.to_int() && b == 't'.to_int() {
    return b'\x02'
  }
  b'\x00'
}

///|
fn emit(out : StringBuilder, c : UInt32, mode : Int32) -> Unit {
  let ix = case_of(c) * 5
  if case_rec[ix + 4] == 0U {
    write_cp(out, c + case_rec[ix + mode])
    return
  }
  let target = c.reinterpret_as_int()
  let mut lo = 0
  let mut hi = special_key.length()
  while lo < hi {
    let m = (lo + hi) / 2
    if special_key[m] < target {
      lo = m + 1
    } else {
      hi = m
    }
  }
  let mut i = special_at[lo]
  for _ in 0..<mode {
    i += special[i] + 1
  }
  let count = special[i]
  for j in 0..<count {
    write_cp(out, special[i + 1 + j].reinterpret_as_uint())
  }
}

///|
fn followed_by_cased(s : StringView) -> Bool {
  let n = s.length()
  let mut at = 0
  while at < n {
    let (c, step) = decode_cp(s, at)
    at += step
    let f = flags_of(c)
    if (f & 8) == 0 {
      return (f & 4) != 0
    }
  }
  false
}

///|
fn above(s : StringView) -> UInt32 {
  let n = s.length()
  let mut at = 0
  while at < n {
    let (c, step) = decode_cp(s, at)
    at += step
    let cc = combining_class(c).to_int()
    if cc == 230 {
      return c
    }
    if cc == 0 {
      break
    }
  }
  0U
}

///|
fn map_case(s : StringView, mode : Int32, lang : Byte) -> String {
  let n = s.length()
  let out = StringBuilder(capacity=n)
  let mut cased = false
  let mut base = 0U
  let mut at = 0
  while at < n {
    let (c, step) = decode_cp(s, at)
    at += step
    if mode == 0 && c == 0x3A3U && cased && !followed_by_cased(s[at:]) {
      write_cp(out, 0x3C2U)
    } else if lang == b'\x01' && (mode == 0 || mode == 3) && c == 0x130U {
      out.write_char('i')
    } else if lang == b'\x01' &&
      (mode == 0 || mode == 3) &&
      c == 73U &&
      (mode == 3 || above(s[at:]) != 0x307U) {
      write_cp(out, 0x131U)
    } else if lang == b'\x01' && (mode == 1 || mode == 2) && c == 105U {
      write_cp(out, 0x130U)
    } else if c == 0x307U &&
      (
        (lang == b'\x01' && mode == 0 && base == 73U) ||
        (
          lang == b'\x02' &&
          (mode == 1 || mode == 2) &&
          (flags_of(base) & 16) != 0
        )
      ) {
      // Drop a dot rendered redundant by the mapping of its base.
    } else if lang == b'\x02' &&
      mode == 0 &&
      (c == 0xCCU || c == 0xCDU || c == 0x128U) {
      out.write_char('i')
      write_cp(out, 0x307U)
      write_cp(
        out,
        if c == 0xCCU {
          0x300U
        } else if c == 0xCDU {
          0x301U
        } else {
          0x303U
        },
      )
    } else {
      emit(out, c, mode)
      if lang == b'\x02' &&
        mode == 0 &&
        (c == 73U || c == 74U || c == 0x12EU) &&
        above(s[at:]) != 0U {
        write_cp(out, 0x307U)
      }
    }
    // Context is always that of the original input, not the characters already emitted.
    if mode == 0 {
      let f = flags_of(c)
      if (f & 8) == 0 {
        cased = (f & 4) != 0
      }
    }
    if lang != b'\x00' {
      let cc = combining_class(c).to_int()
      if cc == 0 || cc == 230 {
        base = c
      }
    }
  }
  out.to_string()
}

///|
/// Greek capitals carry no accents. A diaeresis stays, and one appears where the lost accent told
/// two vowels apart (`μάιος`, `ΜΑΪΟΣ`). The word `ή` alone keeps its accent, to tell it from the article.
fn greek_upper(s : String) -> String {
  let flat = nfd(s)
  let view = flat[:]
  let out = StringBuilder(capacity=view.length())
  let mut after_accent = false
  let mut after_cased = false
  let mut at = 0
  let n = view.length()
  while at < n {
    let (dc, dstep) = decode_cp(view, at)
    let mut next = at + dstep
    let mut accent = false
    let mut dots = false
    let mut iota = false
    // Only Greek letters lose their marks.
    let greek = (dc >= 0x370U && dc < 0x400U) || (dc >= 0x1F00U && dc < 0x2000U)
    while greek && next < n {
      let (mc, mstep) = decode_cp(view, next)
      match mc {
        0x300U | 0x301U | 0x342U => accent = true
        0x308U => dots = true
        0x345U => iota = true
        0x304U | 0x306U | 0x313U | 0x314U => ()
        _ => break
      }
      next += mstep
    }
    let big = map_case(view[at:at + dstep], 1, b'\x00')
    let vowel = match big {
      "Α" | "Ε" | "Η" | "Ι" | "Ο" | "Υ" | "Ω" => true
      _ => false
    }
    let iy = match big {
      "Ι" | "Υ" => true
      _ => false
    }
    if iy && after_accent && !accent {
      dots = true
    }
    out.write_string(big)
    if dots && iy {
      write_cp(out, 0x308U)
    }
    if big == "Η" &&
      accent &&
      !iota &&
      !after_cased &&
      !followed_by_cased(view[next:]) {
      write_cp(out, 0x301U)
    }
    if iota {
      out.write_string("Ι")
    }
    after_accent = vowel && accent && !dots
    let f = flags_of(dc)
    if (f & 8) == 0 {
      after_cased = (f & 4) != 0
    }
    at = next
  }
  nfc(out.to_string())
}
