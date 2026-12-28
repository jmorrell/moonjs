// Target 4 — RegExp Engine & ReDoS Fuel Fuzzer (>= 15,000 cases).
// Hammers RegExp compilation, execution, match/matchAll/replace/replaceAll/split/search
// with adversarial ReDoS patterns, nested quantifiers, overlapping alternations,
// backreferences, lookbehinds, Unicode \p{...}, v-mode sets, modifiers, and mutated patterns
// under tight regexp_steps (max_steps = 10_000UL). Flags any case > 100 ms!

///|
let rx_redos_seeds : ReadOnlyArray[String] = [
  "(a+)+$",
  "(a*)*$",
  "(a+)*$",
  "((a+)+)+$",
  "(a|aa)+$",
  "(a|a?)+$",
  "(a?){25}a{25}",
  "(a{1,3}){20}$",
  "([a-zA-Z]+)*$",
  "(a+)+\\1$",
  "((a+)\\1)+$",
  "(?<g>a+)\\k<g>+$",
  "(a?){12}\\1\\1$",
  "(a+)(?=\\1+b)a+c",
  "(?<=(a+)+)b",
  "(?<!(a|aa)+)b",
  "(?<=(a+)\\1)b",
  "(?<=(.*a){8})b",
  "^(a+)+(?=(b+)+)c",
  "(?:a|ab|aba|abab)+$",
  "(?:(a+)|(aa+))+$",
  "(?<a>a+)|(?<a>b+)\\k<a>+",
  "(?i:(a+)+)$",
  "(?ms-i:(a+|.)+)+$",
  "[a-\\uffff]+$",
  "[\\p{Letter}\\p{Decimal_Number}]+$",
  "[[a-z]--[m-p]]+$",
  "[\\p{ASCII}&&\\p{Letter}]+$",
  "[\\q{a|aa|aaa|aaaa}]+$",
  "(?:[\\p{RGI_Emoji}]+)+$",
  "(\\w+|\\d+|\\s+)+$",
  "((?:a|b|ab)+)+$",
  "(a*+a)+$",
  "\\1(a+)+$",
  "(a+)(b+)\\1+\\2+$",
  "(.*)*x",
  "(.+)+x",
  "(?:(?:a+)+)+b",
  "(?<=(?<x>a+)+\\k<x>)b",
  "^(?:a+){2,100}b$",
  "[\\u0000-\\uFFFF&&[^\\x00-\\x1f]]+",
  "(?i:[\\u017f\\u212a\\u00df]+)+$",
  "((?=a)a+)+$",
  "(?!b)(a+)+$",
  "((a{0,5}){0,5}){0,5}b",
  "(\\b|a+)+$",
  "(^|a+)+$",
  "(a??)+b",
  "(a+?)+?b",
  "((a+?)??)+$",
  "a{0,100000}b",
  "(a|b){10000}c",
  "((a{0,100}){0,100})b",
  "[[\\p{Letter}]--[\\p{ASCII}]]+",
  "[[a-z]--[\\q{a|aa|aaa|aaaa}]]+$",
  "(?<=(?<=(a+)+)a)b",
  "(?:(a)(b)(c)(d)(e)(f)(g)(h)(i)(j))\\10\\9\\8\\7\\6\\5\\4\\3\\2\\1+",
  "(a|b|c|d|e){0,50000}z",
  "(?:a{1,1000}){1,1000}z",
  "[[a-z]&&[a-z]&&[a-z]&&[a-z]]+",
  "(?<=a{1,50000})b",
  "(?<!a{1,50000})b",
]

///|
let rx_flag_pool : ReadOnlyArray[String] = [
  "", "g", "i", "m", "s", "u", "v", "y", "d", "gi", "gu", "gv", "gsu", "dgimsu",
  "dgimsv", "giy", "iu", "iv", "ms", "dg", "uy", "vy",
  // Invalid flag combos (must cleanly throw SyntaxError, never panic!)
  "uv", "gg", "z", "guv",
]

///|
let rx_haystacks : ReadOnlyArray[String] = [
  "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!",
  "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!",
  "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaab",
  "abababababababababababababababababababababababababc",
  "aaaaabbbbbcccccdddddaaaaabbbbb!",
  "",
  "a",
  "\n\r\u2028\u2029aaaaaaaaaaaaaaa!",
  "\u{103FF}aaaaaaa!",
  "a\u017f\u212a\u00dfAAAAaaaa!",
  "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ!",
  "   \t\n  aaaa  bbbb  cccc  !",
]

///|
let rx_atoms : ReadOnlyArray[String] = [
  "a", "b", ".", "\\d", "\\w", "\\s", "\\D", "\\W", "\\S", "\\b", "\\B", "^",
  "$", "\\1", "\\2", "\\0", "\\k<a>", "[a-z]", "[^b]", "[a-\\uffff]",
  "\\p{Letter}", "\\P{ASCII}", "\\p{Script=Greek}", "[\\q{a|aa}]",
  "[[a-z]--[e]]", "[a&&a]", "\\u{61}", "\\x61", "\\cA", "\\uD800",
]

///|
let rx_quants : ReadOnlyArray[String] = [
  "", "+", "*", "?", "+?", "*?", "??", "{2}", "{1,5}", "{0,20}", "{2,}",
  "{0,1000}", "{1,3}?",
]

///|
fn gen_rx_ast(rng : Rng, depth : Int) -> String {
  if depth <= 0 || rng.chance(1, 3) {
    return rng.pick_ro(rx_atoms) + rng.pick_ro(rx_quants)
  }
  let d = depth - 1
  let q = rng.pick_ro(rx_quants)
  match rng.next_int(10) {
    0 => "(" + gen_rx_ast(rng, d) + ")" + q
    1 => "(?:" + gen_rx_ast(rng, d) + ")" + q
    2 => "(?<a>" + gen_rx_ast(rng, d) + ")" + q
    3 => "(?=" + gen_rx_ast(rng, d) + ")"
    4 => "(?!" + gen_rx_ast(rng, d) + ")"
    5 => "(?<=" + gen_rx_ast(rng, d) + ")"
    6 => "(?<!" + gen_rx_ast(rng, d) + ")"
    7 => "(?i:" + gen_rx_ast(rng, d) + ")" + q
    8 => gen_rx_ast(rng, d) + "|" + gen_rx_ast(rng, d)
    _ => gen_rx_ast(rng, d) + gen_rx_ast(rng, d)
  }
}

///|
fn mutate_rx_pattern(rng : Rng, pat : String, other : String) -> String {
  let units : Array[Int] = Array(capacity=pat.length() + 16)
  for i = 0; i < pat.length(); i = i + 1 {
    units.push(pat.code_unit_at(i).to_int())
  }
  let ops = rng.next_range(1, 5)
  for _o = 0; _o < ops; _o = _o + 1 {
    let n = units.length()
    match rng.next_int(8) {
      0 if n > 0 => {
        let idx = rng.next_int(n)
        units[idx] = (units[idx] ^ (1 << rng.next_int(8))) & 0xFFFF
      }
      1 => {
        let idx = if n > 0 { rng.next_int(n + 1) } else { 0 }
        let frag = rng.pick_ro([
          "(", ")", "[", "]", "{", "}", "+", "*", "?", "|", "\\", "^", "$",
          "(?:", "(?<=", "(?<!", "(?=", "(?!", "(?i:", "(?<g>", "\\k<g>", "\\1",
          "\\p{L}", "\\p{", "{0,999999}", "--", "&&", "\\q{a|aa}", "\\uD800",
        ])
        let next : Array[Int] = Array(capacity=n + frag.length())
        for j = 0; j < idx; j = j + 1 { next.push(units[j]) }
        for j = 0; j < frag.length(); j = j + 1 {
          next.push(frag.code_unit_at(j).to_int())
        }
        for j = idx; j < n; j = j + 1 { next.push(units[j]) }
        units.clear()
        for u in next { units.push(u) }
      }
      2 if n > 1 => {
        let idx = rng.next_int(n)
        let dlen = rng.next_range(1, if n - idx < 6 { n - idx } else { 6 })
        let next : Array[Int] = Array(capacity=n - dlen)
        for j = 0; j < idx; j = j + 1 { next.push(units[j]) }
        for j = idx + dlen; j < n; j = j + 1 { next.push(units[j]) }
        units.clear()
        for u in next { units.push(u) }
      }
      3 if n > 0 && other.length() > 0 => {
        let cut1 = rng.next_int(n)
        let cut2 = rng.next_int(other.length())
        let next : Array[Int] = Array(capacity=cut1 + other.length() - cut2)
        for j = 0; j < cut1; j = j + 1 { next.push(units[j]) }
        for j = cut2; j < other.length(); j = j + 1 {
          next.push(other.code_unit_at(j).to_int())
        }
        units.clear()
        for u in next { units.push(u) }
      }
      4 if n > 0 => {
        // Wrap in nested quantifier
        let next : Array[Int] = [40] // '('
        for u in units { next.push(u) }
        next.push(41) // ')'
        next.push(if rng.next_bool() { 43 } else { 42 }) // '+' or '*'
        units.clear()
        for u in next { units.push(u) }
      }
      5 if n > 0 => {
        let cut = rng.next_int(n)
        while units.length() > cut {
          let _ = units.pop()
        }
      }
      _ => ()
    }
  }
  let sb = StringBuilder(capacity=units.length())
  for u in units {
    sb.write_char(u.unsafe_to_char())
  }
  sb.to_string()
}

///|
fn target4_generate(rng : Rng) -> (String, String, String, Int) {
  let mode = rng.next_int(100)
  let pat = if mode < 30 {
    // Adversarial ReDoS pattern (possibly wrapped or combined)
    let p = rng.pick_ro(rx_redos_seeds)
    if rng.chance(1, 3) {
      "(" + p + ")+"
    } else {
      p
    }
  } else if mode < 68 {
    let p1 = rng.pick_ro(rx_redos_seeds)
    let p2 = rng.pick_ro(rx_redos_seeds)
    mutate_rx_pattern(rng, p1, p2)
  } else if mode < 82 {
    // Deep nesting & massive repetition/alternation bombs in regex parser/compiler
    let d = rng.next_range(200, 3000)
    let sb = StringBuilder(capacity=d * 3)
    match rng.next_int(4) {
      0 => {
        for _i = 0; _i < d; _i = _i + 1 { sb.write_string("(?:") }
        sb.write_char('a')
        for _i = 0; _i < d; _i = _i + 1 { sb.write_char(')') }
      }
      1 => {
        for _i = 0; _i < d; _i = _i + 1 { sb.write_char('[') }
        sb.write_char('a')
        for _i = 0; _i < d; _i = _i + 1 { sb.write_char(']') }
      }
      2 => {
        for _i = 0; _i < d; _i = _i + 1 { sb.write_string("a|") }
        sb.write_char('b')
      }
      _ => {
        sb.write_char('[')
        for _i = 0; _i < d; _i = _i + 1 { sb.write_string("a-z") }
        sb.write_string("]+")
      }
    }
    sb.to_string()
  } else {
    gen_rx_ast(rng, rng.next_range(1, 4))
  }
  let flags = rng.pick_ro(rx_flag_pool)
  let input = if rng.chance(1, 5) {
    // Dynamic pathological string
    let ch = rng.pick_ro(["a", "ab", "0", unit_str(0xD800), "\u017f"])
    let rep = rng.next_range(15, 70)
    let sb = StringBuilder(capacity=rep * 2 + 4)
    for _i = 0; _i < rep; _i = _i + 1 { sb.write_string(ch) }
    sb.write_string(rng.pick_ro(["!", "b", "c", ""]))
    sb.to_string()
  } else {
    rng.pick_ro(rx_haystacks)
  }
  // Method: 0=test, 1=exec, 2=match, 3=matchAll, 4=replace, 5=split, 6=search
  let method_id = rng.next_int(7)
  (pat, flags, input, method_id)
}

///|
fn target4_limits() -> @js.SandboxLimits {
  {
    max_steps: 10_000UL,
    heap_limit: 2 * 1024 * 1024,
    max_string_len: 65_536,
    max_array_len: 16_384,
    max_pending_promises: 64,
    max_value_depth: 32,
  }
}

///|
fn target4_build_code(
  pat : String,
  flags : String,
  input : String,
  method_id : Int,
) -> String {
  let jp = json_escape(pat)
  let jf = json_escape(flags)
  let ji = json_escape(input)
  let op = match method_id {
    0 => "r.test(s)"
    1 => "r.exec(s)"
    2 => "s.match(r)"
    3 => "[...s.matchAll(r)]"
    4 => "s.replace(r, '[$&-$1]')"
    5 => "s.split(r)"
    _ => "s.search(r)"
  }
  "const r = new RegExp(\{jp}, \{jf}); const s = \{ji}; \{op};"
}

///|
fn target4_run_case(
  master_seed : UInt64,
  case_idx : Int,
) -> (Bool, Bool, UInt64, String) {
  let rng = Rng::for_case(master_seed, 4, case_idx)
  let (pat, flags, input, method_id) = target4_generate(rng)
  let code = target4_build_code(pat, flags, input, method_id)
  let t0 = fuzz_now_ns()
  let rt = @js.Runtime::new(limits=target4_limits())
  let mut terminated = false
  let ok = try {
    let _ = rt.eval(code, name="rx_fuzz.js")
    true
  } catch {
    @js.JsError(terminated=t, ..) => {
      terminated = t
      false
    }
  }
  rt.dispose()
  let elapsed_ns = fuzz_now_ns() - t0
  (ok, terminated, elapsed_ns, code)
}
