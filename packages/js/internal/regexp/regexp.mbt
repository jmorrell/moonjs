// ECMAScript regular expressions (ES2026 with Annex B), for `RegExp`, the String methods and the
// HTML `pattern` attribute. Nothing here knows about JavaScript objects.
// Ported from .upstream/blood-browser/pkg/engine/js/regexp.blood.

///|
/// Why a pattern or its flags are refused, in V8's words. `pos` is a UTF-16 offset in the pattern.
#derive(Eq, Debug)
pub suberror RegExpError {
  RegExpError(message~ : String, pos~ : UInt32)
}

///|
#derive(Eq, Debug)
pub(all) struct Flags {
  indices : Bool
  global : Bool
  ignore_case : Bool
  multiline : Bool
  dot_all : Bool
  unicode : Bool
  unicode_sets : Bool
  sticky : Bool
}

///|
/// What a search came to. `Budget` means it was given up: too many steps or too much memory.
#derive(Eq, Debug)
pub(all) enum Outcome {
  Match
  NoMatch
  Budget
}

///|
/// A sensible budget: well under a second of work.
pub const STEPS : UInt64 = 100_000_000UL

///|
/// A compiled pattern. Immutable, so one can serve any number of searches.
pub struct Regex {
  flags : Flags
  /// Capture groups, not counting the whole match.
  group_count : UInt32
  /// In the order the names appear. A name can come more than once.
  group_names : Array[GroupName]
  priv code : Array[Inst]
  /// Captures (two each, the whole match first), then loop counters and positions.
  priv mut regs : UInt32
  priv loops : Array[Loop]
  /// Literal text, as code units.
  priv text : Array[UInt16]
  /// Groups of the back references that name several.
  priv refs : Array[UInt32]
  priv tries : Array[Trie]
  /// Classes: 256 bits each, and the rest of the characters.
  priv bits : Array[UInt64]
  priv wide : Array[Wide]
  priv ranges : Array[UInt32]
  /// 258 bytes for each `Split` that can look ahead: which way a character, any other character
  /// (256) or the end (257) allows. 1 the first, 2 the second.
  priv tables : Array[Byte]
  /// Canonical characters, when something must fold while matching.
  priv mut canon_from : Array[UInt32]
  priv mut canon_to : Array[UInt32]
  priv mut seek : Seek
  /// For `Seek::Text`: the text every match starts with, in `text`. For `Seek::Unit`: the one unit.
  priv mut seek_from : UInt32
  priv mut seek_len : UInt32
  /// For `Seek::Class`: the characters no match starts with.
  priv mut seek_class : UInt32
  /// Whether a match can be empty at the end of the input.
  priv mut seek_end : Bool
  /// A character every match has, or `EOF`.
  priv mut need : UInt32
  /// 1 + the loop a match starts with, if it has no upper bound. Where a match failed, it also
  /// fails for every start inside the run that loop took.
  priv mut lead : UInt32
  /// By instruction: 1 + an index into `spots`, or 0.
  priv memo : Array[UInt32]
  priv spots : Array[Spot]
  priv live : Array[Live]
  /// Bits per input position to remember every state, or 0 when states can't be remembered.
  priv mut slots : UInt64
}

///|
/// Compiles a pattern given as UTF-16 with its flags.
pub fn compile(
  pattern : ArrayView[UInt16],
  flags : String,
) -> Regex raise RegExpError {
  let work_used : FixedArray[UInt64] = [0UL]
  compile_accounted(pattern, flags, 32_000_000UL, MAX_CODE, work_used)
}

///|
/// Compiles a pattern under explicit parse-work and code-size budgets, recording
/// total work consumed in `work_used[0]` even when compilation raises `RegExpError`.
pub fn compile_accounted(
  pattern : ArrayView[UInt16],
  flags : String,
  work_budget : UInt64,
  max_code : Int,
  work_used : FixedArray[UInt64],
) -> Regex raise RegExpError {
  let f = parse_flags(flags)
  let cap_work = if work_budget > 32_000_000UL {
    32_000_000UL
  } else {
    work_budget
  }
  let cap_code = if max_code < 64 {
    64
  } else if max_code > MAX_CODE {
    MAX_CODE
  } else {
    max_code
  }
  let tree = parse(
    pattern,
    f.unicode || f.unicode_sets,
    f.unicode_sets,
    f.ignore_case,
    f.multiline,
    f.dot_all,
    work_budget=cap_work,
    max_nodes=cap_code,
    work_out=Some(work_used),
  )
  let (r, plan_used) = generate(tree, f, max_code=cap_code)
  work_used[0] = work_used[0] + r.code.length().to_uint64() + plan_used
  r
}

///|
/// Compiles a pattern under explicit parse-work and code-size budgets, returning
/// `(compiled, work_used)` so callers can debit VM fuel and enforce heap caps.
pub fn compile_with_budget(
  pattern : ArrayView[UInt16],
  flags : String,
  work_budget : UInt64,
  max_code : Int,
) -> (Regex, UInt64) raise RegExpError {
  let work_used : FixedArray[UInt64] = [0UL]
  let r = compile_accounted(pattern, flags, work_budget, max_code, work_used)
  (r, work_used[0])
}

///|
/// The syntax errors of `compile`, without making a program.
pub fn check(
  pattern : ArrayView[UInt16],
  flags : String,
) -> Unit raise RegExpError {
  let work_used : FixedArray[UInt64] = [0UL]
  check_accounted(pattern, flags, 32_000_000UL, MAX_CODE, work_used)
}

///|
/// Syntax-check a pattern under explicit work and node budgets, recording work
/// consumed in `work_used[0]` even when validation fails.
pub fn check_accounted(
  pattern : ArrayView[UInt16],
  flags : String,
  work_budget : UInt64,
  max_nodes : Int,
  work_used : FixedArray[UInt64],
) -> Unit raise RegExpError {
  let f = parse_flags(flags)
  let cap_work = if work_budget > 32_000_000UL {
    32_000_000UL
  } else {
    work_budget
  }
  let cap_nodes = if max_nodes < 64 {
    64
  } else if max_nodes > MAX_CODE {
    MAX_CODE
  } else {
    max_nodes
  }
  let _ = parse(
    pattern,
    f.unicode || f.unicode_sets,
    f.unicode_sets,
    f.ignore_case,
    f.multiline,
    f.dot_all,
    work_budget=cap_work,
    max_nodes=cap_nodes,
    work_out=Some(work_used),
  )
}

///|
/// Bytes a program holds, roughly.
pub fn Regex::weight(self : Regex) -> UInt64 {
  let mut n = 512UL +
    self.code.length().to_uint64() * 16UL +
    self.loops.length().to_uint64() * 48UL +
    self.text.length().to_uint64() * 2UL +
    self.refs.length().to_uint64() * 4UL +
    self.bits.length().to_uint64() * 8UL +
    self.wide.length().to_uint64() * 12UL +
    self.ranges.length().to_uint64() * 4UL +
    self.tables.length().to_uint64() +
    (self.canon_from.length().to_uint64() + self.canon_to.length().to_uint64()) *
    4UL
  for t in self.tries {
    n += 96UL +
      t.nodes.length().to_uint64() * 12UL +
      (t.chars.length().to_uint64() + t.to.length().to_uint64()) * 4UL
  }
  n
}

///|
/// Reads `dgimsuvy` in any order. Repeated and unknown letters, and `u` with `v`, are refused.
pub fn parse_flags(flags : String) -> Flags raise RegExpError {
  let mut indices = false
  let mut global = false
  let mut ignore_case = false
  let mut multiline = false
  let mut dot_all = false
  let mut unicode = false
  let mut unicode_sets = false
  let mut sticky = false
  for i in 0..<flags.length() {
    let c = flags[i].to_int()
    let again = if c == 'd'.to_int() {
      let prev = indices
      indices = true
      prev
    } else if c == 'g'.to_int() {
      let prev = global
      global = true
      prev
    } else if c == 'i'.to_int() {
      let prev = ignore_case
      ignore_case = true
      prev
    } else if c == 'm'.to_int() {
      let prev = multiline
      multiline = true
      prev
    } else if c == 's'.to_int() {
      let prev = dot_all
      dot_all = true
      prev
    } else if c == 'u'.to_int() {
      let prev = unicode
      unicode = true
      prev
    } else if c == 'v'.to_int() {
      let prev = unicode_sets
      unicode_sets = true
      prev
    } else if c == 'y'.to_int() {
      let prev = sticky
      sticky = true
      prev
    } else {
      true
    }
    if again {
      refuse("Invalid flags", i)
    }
  }
  if unicode && unicode_sets {
    refuse("Invalid flags", 0)
  }
  {
    indices,
    global,
    ignore_case,
    multiline,
    dot_all,
    unicode,
    unicode_sets,
    sticky,
  }
}
