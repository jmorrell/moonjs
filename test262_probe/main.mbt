// Native CLI probe for running Test262 manifests, eval snippets, and native benchmarks.

///|
#borrow(path)
extern "C" fn probe_read_file(path : Bytes) -> Bytes = "probe_read_file"

///|
#borrow(dir)
extern "C" fn probe_list_dir(dir : Bytes) -> Bytes = "probe_list_dir"

///|
extern "C" fn probe_now_ns() -> UInt64 = "probe_now_ns"

///|
#borrow(data)
extern "C" fn probe_write_stdout(data : Bytes) -> Unit = "probe_write_stdout"

///|
fn read_text(path : String) -> String {
  let bytes = probe_read_file(@utf8.encode(path))
  @utf8.decode_lossy(bytes[:])
}

///|
fn list_dir(dir : String) -> Array[String] {
  let raw = @utf8.decode_lossy(probe_list_dir(@utf8.encode(dir))[:])
  let out : Array[String] = []
  for part in raw.split("\n") {
    let s = part.to_owned()
    if s.length() > 0 {
      out.push(s)
    }
  }
  out
}

///|
fn write_line(s : String) -> Unit {
  probe_write_stdout(@utf8.encode(s + "\n"))
}

///|
fn parent_dir(path : String) -> String {
  let mut last = -1
  for i = 0; i < path.length(); i = i + 1 {
    if path.code_unit_at(i).to_int() == 47 {
      last = i
    }
  }
  if last <= 0 {
    "."
  } else {
    path[:last].to_owned()
  }
}

///|
fn json_escape_str(s : String) -> String {
  let sb = StringBuilder(capacity=s.length() + 4)
  sb.write_char('"')
  for i = 0; i < s.length(); i = i + 1 {
    let u = s.code_unit_at(i).to_int()
    if u == 34 {
      sb.write_string("\\\"")
    } else if u == 92 {
      sb.write_string("\\\\")
    } else if u == 10 {
      sb.write_string("\\n")
    } else if u == 13 {
      sb.write_string("\\r")
    } else if u == 9 {
      sb.write_string("\\t")
    } else if u < 32 {
      sb.write_string("\\u00")
      let hex = "0123456789abcdef"
      sb.write_char(hex.code_unit_at((u >> 4) & 15).to_int().unsafe_to_char())
      sb.write_char(hex.code_unit_at(u & 15).to_int().unsafe_to_char())
    } else {
      sb.write_char(u.unsafe_to_char())
    }
  }
  sb.write_char('"')
  sb.to_string()
}

///|
fn run_case(parts : Array[String]) -> String {
  let file = parts[0]
  let mode = parts[1]
  let phase = parts[2]
  let expected = parts[3]
  let is_async = parts[4] == "async"
  let source = read_text(file)
  let harnesses : Array[(String, String)] = []
  for i = 5; i < parts.length(); i = i + 1 {
    harnesses.push((parts[i], read_text(parts[i])))
  }
  let url = "https://suite.test\{file}"
  let fixtures : Array[(String, String)] = []
  let binary_fixtures : Array[(String, Bytes)] = []
  if mode == "module" || source.contains("import") {
    let dir = parent_dir(file)
    let siblings = list_dir(dir)
    let references = StringBuilder()
    fixtures.push((url, source))
    for i = 0; i < siblings.length(); i = i + 1 {
      let name = siblings[i]
      if name.contains("_FIXTURE") {
        let p = "\{dir}/\{name}"
        let raw = probe_read_file(@utf8.encode(p))
        let txt = @utf8.decode_lossy(raw[:])
        fixtures.push(("https://suite.test\{p}", txt))
        binary_fixtures.push(("https://suite.test\{p}", raw))
        if name.has_suffix("_FIXTURE.js") || name.has_suffix("_FIXTURE.json") {
          references.write_string(txt)
        }
      }
    }
    let refs_str = references.to_string()
    for i = 0; i < siblings.length(); i = i + 1 {
      let name = siblings[i]
      if name.has_suffix(".js") &&
        !name.has_suffix("_FIXTURE.js") &&
        refs_str.contains("./\{name}") {
        let p = "\{dir}/\{name}"
        if p != file {
          fixtures.push(("https://suite.test\{p}", read_text(p)))
        }
      }
    }
  }
  let case_start = probe_now_ns()
  @js.run_test262_case(
    source,
    url,
    mode,
    phase,
    expected,
    is_async,
    harnesses,
    fixtures,
    binary_fixtures~,
    clock=Some(fn() {
      1700000000000.0 + ((probe_now_ns() - case_start) / 1_000_000UL).to_double()
    }),
  )
}

///|
fn main {
  let args = @env.args()
  if args.length() < 2 {
    write_line("usage: test262_probe <manifest> | --eval <code> | --bench")
    return
  }
  if args[1] == "--eval" && args.length() >= 3 {
    let rt = @js.Runtime::new()
    try {
      write_line(rt.eval_to_string(args[2]))
    } catch {
      @js.JsError(message~, ..) => write_line("ERROR: \{message}")
    }
    return
  }
  if args[1] == "--bench" {
    // Native benchmark mode for Milestone B3 comparison
    let t0 = probe_now_ns()
    let mut sum_spin_ns = 0UL
    for _i = 0; _i < 100; _i = _i + 1 {
      let s0 = probe_now_ns()
      let _rt = @js.Runtime::new()
      sum_spin_ns = sum_spin_ns + (probe_now_ns() - s0)
    }
    let spin_us = (sum_spin_ns / 100UL).to_double() / 1000.0
    let rt = @js.Runtime::new()
    let f0 = probe_now_ns()
    let fib_res = try {
      rt.eval_to_string(
        "function fib(n){return n<2?n:fib(n-1)+fib(n-2);} fib(28)",
      )
    } catch {
      @js.JsError(message~, ..) => "ERR:\{message}"
    }
    let fib_ms = (probe_now_ns() - f0).to_double() / 1_000_000.0
    let j0 = probe_now_ns()
    let json_res = try {
      rt.eval_to_string(
        "let o={items:[]};for(let i=0;i<2000;i++)o.items.push({id:i,name:'item-'+i,ok:i%2===0});let s=JSON.stringify(o);JSON.parse(s).items.length",
      )
    } catch {
      @js.JsError(message~, ..) => "ERR:\{message}"
    }
    let json_ms = (probe_now_ns() - j0).to_double() / 1_000_000.0
    let total_ms = (probe_now_ns() - t0).to_double() / 1_000_000.0
    write_line(
      "{\"spin_us\":\{spin_us},\"fib28_ms\":\{fib_ms},\"fib28\":\{json_escape_str(fib_res)},\"json2k_ms\":\{json_ms},\"json2k\":\{json_escape_str(json_res)},\"total_ms\":\{total_ms}}",
    )
    return
  }
  let manifest = read_text(args[1])
  for raw_line in manifest.split("\n") {
    let line = raw_line.to_owned()
    if line.length() == 0 {
      continue
    }
    let parts : Array[String] = []
    for p in line.split("\t") {
      parts.push(p.to_owned())
    }
    if parts.length() < 5 {
      continue
    }
    let start = probe_now_ns()
    let status = run_case(parts)
    let ns = probe_now_ns() - start
    write_line("\{ns}\t\{json_escape_str(status)}")
  }
}
