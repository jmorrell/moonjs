// Use the engine's own RegExp grammar for literal early errors. The lexer
// already found the delimiters, and the pattern in the AST stays WTF-8.
// Ported from .upstream/blood-browser/pkg/engine/js/early_regex.blood.

///|
fn check_regex(p : Parser, r : RegexToken) -> Unit raise Bad {
  let len = p.names.strs[r.pattern.reinterpret_as_int()].len.reinterpret_as_int()
  let units : Array[UInt16] = Array(capacity=len)
  let mut i = r.from.reinterpret_as_int() + 1
  let end = i + len
  while i < end {
    let d = decode(p.src, i)
    if d.ch < 0x10000U {
      units.push(d.ch.to_uint16())
    } else {
      units.push((0xD800U + ((d.ch - 0x10000U) >> 10)).to_uint16())
      units.push((0xDC00U + (d.ch & 1023U)).to_uint16())
    }
    i += d.len
  }
  let flags = utf8_lossy_to_string(name_bytes(p, r.flags))
  let budget = if p.options.regex_budget > 0UL {
    if p.options.regex_work >= p.options.regex_budget {
      raise fault(p, r.from, "Execution step limit exceeded")
    }
    p.options.regex_budget - p.options.regex_work
  } else {
    32_000_000UL
  }
  let max_nodes = if p.options.max_nodes > 0 {
    p.options.max_nodes
  } else {
    4_000_000
  }
  let used : FixedArray[UInt64] = [0UL]
  @regexp.check_accounted(units[:], flags, budget, max_nodes, used) catch {
    @regexp.RegExpError(message~, pos=_) => {
      p.options.regex_work = p.options.regex_work + used[0]
      if p.options.regex_budget > 0UL &&
        p.options.regex_work >= p.options.regex_budget {
        raise fault(p, r.from, "Execution step limit exceeded")
      }
      raise fault(p, r.from, "Invalid regular expression: \{message}")
    }
  }
  p.options.regex_work = p.options.regex_work + used[0]
  if p.options.regex_budget > 0UL &&
    p.options.regex_work >= p.options.regex_budget {
    raise fault(p, r.from, "Execution step limit exceeded")
  }
}
