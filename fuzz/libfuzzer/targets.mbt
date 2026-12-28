// Coverage-guided libFuzzer + ASan/UBSan target entrypoints for MoonJS.
// Compiled to native C via `moon build fuzz/libfuzzer --target native --release`
// and linked with Homebrew LLVM libFuzzer + AddressSanitizer + UBSan.

///|
fn eval_limits() -> @js.SandboxLimits {
  {
    max_steps: 25_000UL,
    heap_limit: 2 * 1024 * 1024,
    max_string_len: 32_768,
    max_array_len: 8_192,
    max_pending_promises: 64,
    max_value_depth: 32,
  }
}

///|
fn tight_limits() -> @js.SandboxLimits {
  {
    max_steps: 15_000UL,
    heap_limit: 96 * 1024,
    max_string_len: 512,
    max_array_len: 64,
    max_pending_promises: 8,
    max_value_depth: 16,
  }
}

///|
fn regexp_limits() -> @js.SandboxLimits {
  {
    max_steps: 10_000UL,
    heap_limit: 2 * 1024 * 1024,
    max_string_len: 16_384,
    max_array_len: 4_096,
    max_pending_promises: 16,
    max_value_depth: 32,
  }
}

///|
fn decode_utf16_le_raw(data : BytesView) -> String {
  let pairs = data.length() / 2
  let sb = StringBuilder(capacity=pairs)
  for i = 0; i < pairs; i = i + 1 {
    let lo = data[i * 2].to_int()
    let hi = data[i * 2 + 1].to_int()
    let cu = lo | (hi << 8)
    sb.write_char(cu.unsafe_to_char())
  }
  sb.to_string()
}

///|
fn bytes_to_fuzz_string(data : BytesView) -> String {
  if data.length() > 0 && data[0] == b'\x01' {
    return decode_utf16_le_raw(data[1:])
  }
  @utf8.decode_lossy(data)
}

///|
/// Target 1: untrusted JS source -> parse / compile / eval under strict fuel & heap budgets.
#export_name("libfuzz_eval")
pub fn libfuzz_eval(data : Bytes) -> Int {
  if data.length() == 0 || data.length() > 16_384 {
    return 0
  }
  let (web_globals, slice) = if data[0] == b'\x02' {
    (true, data[1:])
  } else if data[0] == b'\x03' {
    (false, data[1:])
  } else {
    (true, data[:])
  }
  let src = bytes_to_fuzz_string(slice)
  let rt = @js.Runtime::new(limits=eval_limits(), web_globals~)
  try {
    let _ = rt.eval(src, name="fuzz.js")
  } catch {
    @js.JsError(..) => ()
  }
  rt.dispose()
  0
}

///|
/// Target 2: untrusted MSBC v1 bytecode bytes -> decode, re-encode, and execute under strict budgets.
#export_name("libfuzz_msbc")
pub fn libfuzz_msbc(data : Bytes) -> Int {
  if data.length() == 0 || data.length() > 65_536 {
    return 0
  }
  let compiled = try {
    Some(@js.CompiledScript::from_bytes(data))
  } catch {
    @js.JsError(..) => None
  }
  match compiled {
    Some(script) => {
      let _ = script.to_bytes()
      let rt = @js.Runtime::new(limits=eval_limits())
      try {
        let _ = rt.run_compiled(script)
      } catch {
        @js.JsError(..) => ()
      }
      rt.dispose()
    }
    None => ()
  }
  0
}

///|
let crc32_nibbles : ReadOnlyArray[UInt32] = [
  0x0000_0000U, 0x1DB7_1064U, 0x3B6E_20C8U, 0x26D9_30ACU, 0x76DC_4190U, 0x6B6B_51F4U,
  0x4DB2_6158U, 0x5005_713CU, 0xEDB8_8320U, 0xF00F_9344U, 0xD6D6_A3E8U, 0xCB61_B38CU,
  0x9B64_C2B0U, 0x86D3_D2D4U, 0xA00A_E278U, 0xBDBDF21CU,
]

///|
fn crc32_step(crc : UInt32, b : UInt32) -> UInt32 {
  let c1 = crc32_nibbles[((crc ^ b) & 15U).reinterpret_as_int()] ^ (crc >> 4)
  crc32_nibbles[((c1 ^ (b >> 4)) & 15U).reinterpret_as_int()] ^ (c1 >> 4)
}

///|
fn fix_mjsn_crc32(data : Bytes) -> Bytes {
  let n = data.length()
  let arr : Array[Byte] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    arr.push(data[i])
  }
  let mut crc = 0xFFFF_FFFFU
  for i = 12; i < n; i = i + 1 {
    crc = crc32_step(crc, arr[i].to_uint())
  }
  crc = crc ^ 0xFFFF_FFFFU
  arr[8] = crc.to_byte()
  arr[9] = (crc >> 8).to_byte()
  arr[10] = (crc >> 16).to_byte()
  arr[11] = (crc >> 24).to_byte()
  Bytes::from_array(arr)
}

///|
fn mjsn_namespaces() -> Map[String, Array[(String, Int)]] {
  Map([
    ("tools", [("approve", 1), ("echo", 1), ("fail", 0)]),
    ("github", [("issues", 1), ("comments", 1)]),
  ])
}

///|
/// Target 3: untrusted MJSN v1 snapshot bytes -> from_bytes + to_bytes + step + to_bytes.
/// On 7/8 of inputs carrying the `MJSN` magic, recomputes valid IEEE CRC32 over `data[12:]`
/// so libFuzzer spends most of its time deep inside the object-graph validator & VM resume,
/// while still testing corrupt-CRC rejection on 1/8 of inputs and arbitrary headers.
#export_name("libfuzz_mjsn")
pub fn libfuzz_mjsn(data : Bytes) -> Int {
  if data.length() == 0 || data.length() > 65_536 {
    return 0
  }
  let mut blob = data
  let mut ctl0 = 0
  let mut ctl1 = 0
  if data.length() >= 12 &&
    data[0] == b'M' &&
    data[1] == b'J' &&
    data[2] == b'S' &&
    data[3] == b'N' {
    ctl0 = data[8].to_int()
    ctl1 = data[9].to_int()
    if (ctl0 & 7) != 0 {
      blob = fix_mjsn_crc32(data)
    }
  }
  let limits = if (ctl0 & 8) != 0 { tight_limits() } else { eval_limits() }
  let expected_namespaces : Map[String, Array[(String, Int)]]? = if (ctl0 & 16) != 0 {
    Some(mjsn_namespaces())
  } else {
    None
  }
  let expected_web_globals : Bool? = match (ctl0 >> 5) & 3 {
    2 => Some(true)
    3 => Some(false)
    _ => None
  }
  let restored = try {
    Some(
      @js.SandboxSession::from_bytes(
        blob,
        limits~,
        expected_namespaces~,
        expected_web_globals~,
      ),
    )
  } catch {
    @js.JsError(..) => None
  }
  match restored {
    Some(session) => {
      try {
        let _ = session.to_bytes()
      } catch {
        @js.JsError(..) => ()
      }
      let pending = session.pending_calls()
      let resolutions : Array[@js.HostCallResolution] = []
      for i = 0; i < pending.length(); i = i + 1 {
        let p = pending[i]
        let r = match (ctl1 + i) & 3 {
          0 => @js.HostCallResolution::ok(p.promise_id, "true")
          1 => @js.HostCallResolution::ok(p.promise_id, "[1,2,3]")
          2 => @js.HostCallResolution::ok(p.promise_id, "{\"ok\":1}")
          _ => @js.HostCallResolution::err(p.promise_id, "fuzz-err")
        }
        resolutions.push(r)
      }
      let _ = session.step(resolutions[:])
      try {
        let _ = session.to_bytes()
      } catch {
        @js.JsError(..) => ()
      }
      session.dispose()
    }
    None => ()
  }
  0
}

///|
priv struct RxRunner {
  mut rt : @js.Runtime?
  mut fn_root : @js.Root?
  mut uses : Int
}

///|
let rx_runner : RxRunner = { rt: None, fn_root: None, uses: 0 }

///|
let rx_driver_src : String =
  #|function __rx_fuzz(pat, flags, input, mode) {
  #|  const r = new RegExp(pat, flags);
  #|  switch (mode) {
  #|    case 0: return r.test(input);
  #|    case 1: return r.exec(input);
  #|    case 2: return input.match(r);
  #|    case 3: {
  #|      const out = [];
  #|      let n = 0;
  #|      for (const m of input.matchAll(r)) {
  #|        out.push(m[0]);
  #|        if (++n >= 16) break;
  #|      }
  #|      return out;
  #|    }
  #|    case 4: return input.replace(r, "[$&-$1-$<g>]");
  #|    case 5: return input.split(r, 16);
  #|    default: return input.search(r);
  #|  }
  #|}
  #|__rx_fuzz;

///|
fn ensure_rx_runner() -> (@js.Runtime, @js.Root) {
  match (rx_runner.rt, rx_runner.fn_root) {
    (Some(rt), Some(root)) =>
      if !rt.is_terminated() &&
        rx_runner.uses < 128 &&
        rt.heap_bytes() < 512UL * 1024UL {
        rt.reset_budget()
        rx_runner.uses = rx_runner.uses + 1
        return (rt, root)
      } else {
        rt.unroot(root)
        rt.dispose()
        rx_runner.rt = None
        rx_runner.fn_root = None
      }
    _ => ()
  }
  let rt = @js.Runtime::new(limits=regexp_limits(), web_globals=false)
  let fn_val = try {
    rt.eval_script(rx_driver_src, "rx_driver.js")
  } catch {
    @js.Throw(_) => @js.val_undefined
  }
  let root = rt.root(fn_val)
  rx_runner.rt = Some(rt)
  rx_runner.fn_root = Some(root)
  rx_runner.uses = 1
  (rt, root)
}

///|
fn decode_flags_byte(b : Int) -> String {
  let sb = StringBuilder(capacity=8)
  if (b & 1) != 0 { sb.write_char('g') }
  if (b & 2) != 0 { sb.write_char('i') }
  if (b & 4) != 0 { sb.write_char('m') }
  if (b & 8) != 0 { sb.write_char('s') }
  if (b & 16) != 0 { sb.write_char('u') }
  if (b & 32) != 0 { sb.write_char('y') }
  if (b & 64) != 0 { sb.write_char('d') }
  if (b & 128) != 0 { sb.write_char('v') }
  sb.to_string()
}

///|
/// Target 4: untrusted RegExp pattern + flags + input under strict ReDoS fuel budget.
/// Input wire layout:
///   byte 0: flags bitmask (g,i,m,s,u,y,d,v) — note bit4+bit7 sets both u&v (invalid combo tested!)
///   byte 1: bits 0..2 = method (0..6), bit 3 = raw-flags mode (split on 2nd NUL),
///           bit 4 = raw UTF-16 mode for pattern/input
///   byte 2..: pattern \0 input [ \0 raw_flags ]
#export_name("libfuzz_regexp")
pub fn libfuzz_regexp(data : Bytes) -> Int {
  if data.length() < 2 || data.length() > 8_192 {
    return 0
  }
  let b0 = data[0].to_int()
  let b1 = data[1].to_int()
  let mode = b1 & 7
  let raw_flags_mode = (b1 & 8) != 0
  let raw_utf16 = (b1 & 16) != 0
  let body = data[2:]
  let mut nul1 = -1
  let mut nul2 = -1
  for i = 0; i < body.length(); i = i + 1 {
    if body[i] == b'\x00' {
      if nul1 < 0 {
        nul1 = i
      } else if nul2 < 0 {
        nul2 = i
        break
      }
    }
  }
  let (pat_view, inp_view, flags) = if nul1 < 0 {
    (body, b"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaab"[:], decode_flags_byte(b0))
  } else if raw_flags_mode && nul2 > nul1 {
    (
      body[:nul1],
      body[nul1 + 1:nul2],
      @utf8.decode_lossy(body[nul2 + 1:]),
    )
  } else {
    (body[:nul1], body[nul1 + 1:], decode_flags_byte(b0))
  }
  let pat = if raw_utf16 {
    decode_utf16_le_raw(pat_view)
  } else {
    @utf8.decode_lossy(pat_view)
  }
  let input = if raw_utf16 {
    decode_utf16_le_raw(inp_view)
  } else {
    @utf8.decode_lossy(inp_view)
  }
  let (rt, root) = ensure_rx_runner()
  try {
    let _ = rt.call_rooted_js(
      root,
      [
        @js.JsValue::String(pat),
        @js.JsValue::String(flags),
        @js.JsValue::String(input),
        @js.JsValue::Number(mode.to_double()),
      ][:],
    )
  } catch {
    @js.JsError(..) => ()
  }
  0
}

///|
let eval_seeds : ReadOnlyArray[String] = [
  "1 + 2 * 3;",
  "function f(a, b = a + 1, ...r) { return [a, b, r, arguments.length]; } f(1, undefined, 3, 4);",
  "class A { #p = 10; static #s = 20; m() { return this.#p + A.#s; } } class B extends A { m() { return super.m() + 1; } } new B().m();",
  "async function af(x) { try { return await Promise.resolve(x + 1); } finally { x += 2; } } af(5);",
  "function* g() { try { yield 1; yield* [2, 3]; } finally { yield 4; } } [...g()];",
  "const p = new Proxy({ a: 1 }, { get(t, k) { return k in t ? t[k] : 42; } }); p.a + p.b;",
  "const ab = new ArrayBuffer(16, { maxByteLength: 32 }); const ta = new Int32Array(ab); ta[0] = 7; ab.resize(24); ta.length;",
  "const m = new Map([[1, 'a'], [2, 'b']]); const s = new Set([1, 2, 3]); s.union(new Set([3, 4])).size + m.size;",
  "const u = new URL('https://example.com:8080/a/b?x=1&y=2#h'); u.searchParams.sort(); new TextDecoder().decode(new TextEncoder().encode(u.href));",
  "const o = { a: [1, 2], d: new Date(1700000000000), r: /ab/gi }; o.self = o; structuredClone(o).a.length;",
  "const ac = new AbortController(); ac.abort('stop'); ac.signal.aborted && ac.signal.reason;",
  "Temporal.PlainDate.from('2026-12-28').add({ days: 5 }).toString();",
  "'e\\u0301\\uFB01\\u1E9B\\u0323'.normalize('NFC') + 'e\\u0301'.normalize('NFD') + '\\uFB01'.normalize('NFKC') + '\\u1E9B\\u0323'.normalize('NFKD');",
  "const bi = 123456789012345678901234567890n; (bi * bi / 7n) ^ (bi << 3n);",
  "JSON.parse('{\"a\":[1,true,null,-0.5,\"hi\\\\u0041\"]}'); JSON.stringify({ x: 1, y: [2, 3] });",
  "{ using s = new DisposableStack(); s.defer(() => {}); } try { throw new AggregateError([new TypeError('a')], 'b'); } catch (e) { e.errors.length; }",
  "const tag = (s, ...v) => s.raw.join(',') + ':' + v.join(','); tag`a\\nb${1}c${2}`;",
  "eval('let x = 1; x + 2'); new Function('a', 'b', 'return a + b')(3, 4);",
  "atob(btoa('hello world!')) === 'hello world!';",
  "[3, 1, 4, 1, 5].toSorted().with(0, 9).toReversed().flatMap(x => [x, x * 2]);",
]

///|
let rx_seeds : ReadOnlyArray[(Int, Int, String, String)] = [
  (0, 0, "(a+)+$", "aaaaaaaaaaaaaaaaaaaaaaaaaaaa!"),
  (1, 1, "(a|aa)+$", "aaaaaaaaaaaaaaaaaaaaaaaaaaaa!"),
  (2, 2, "(?i:[\\u017f\\u212a\\u00df]+)+$", "a\u017f\u212a\u00dfAAAA!"),
  (16, 1, "[\\p{Letter}\\p{Decimal_Number}]+", "abc123\u03b1\u03b2!"),
  (128, 1, "[[a-z]--[m-p]]+", "abcdefghijklqrstuvwxyz"),
  (128, 1, "[\\p{ASCII}&&\\p{Letter}]+", "HelloWorld123"),
  (128, 1, "[\\q{a|aa|aaa|aaaa}]+$", "aaaaaaaaaaaaaaaaaaaa!"),
  (1, 3, "(?<g>a+)\\k<g>+", "aaaaaabaaa"),
  (0, 4, "(?<=(a+)+)b", "aaaaaaaaaaaaaaaaaaaaab"),
  (1, 5, "(?<!(a|aa)+)b", "aaaaaaaaaaab"),
  (65, 1, "(?ms-i:(a+|.)+)+$", "aaa\nbbb!"),
  (32, 1, "(\\w+|\\d+|\\s+)+$", "abc123   !"),
  (16, 4, "([a-z]+)-(\\d+)", "foo-123 bar-456"),
  (0, 6, "(a?){20}a{20}", "aaaaaaaaaaaaaaaaaaaa"),
  (144, 0, "a+", "aaa"), // u+v invalid flags seed
]

///|
let mjsn_seed_scripts : ReadOnlyArray[String] = [
  "const ok = await tools.approve('deploy'); return ok ? 'yes' : 'no';",
  "let c = 0; const inc = () => ++c; const cyc = { a: 1 }; cyc.self = cyc; const m = new Map([[cyc, 2]]); const st = new Set([1, cyc]); console.log('hi', c); const [a, b] = await Promise.all([github.issues('bug'), tools.approve('go')]); return [a, b, inc(), m.get(cyc), st.size];",
  "const ab = new ArrayBuffer(16, { maxByteLength: 32 }); const u8 = new Uint8Array(ab); u8[0] = 7; const dv = new DataView(ab); const px = new Proxy({ x: 1 }, { get(t, k) { return t[k]; } }); const rx = /abc(\\d+)/gi; const bi = 12345678901234567890n; const r = await tools.echo(1); return [r, u8[0], dv.getUint8(0), px.x, rx.test('abc1'), bi.toString()];",
  "class Base { #s = 42; getS() { return this.#s; } } class Sub extends Base { #t = 9; both() { return this.getS() + this.#t; } } const inst = new Sub(); function* gen(x) { yield x; yield x + 1; } const it = gen(5); it.next(); const ok = await tools.approve('cls'); return [ok, inst.both(), it.next().value];",
  "const u = new URL('https://example.com/p?a=1'); const dec = new TextDecoder('utf-8', { fatal: true }); const part = dec.decode(new Uint8Array([0xF0, 0x9F]), { stream: true }); const ok = await tools.approve('web'); return [ok, u.href, part + dec.decode(new Uint8Array([0x98, 0x80]))];",
  "let fin = 0; async function f() { try { return await tools.approve('fin'); } finally { fin = await tools.echo(99); } } return [await f(), fin];",
  "console.log('done'); return { ok: true, n: 42 };",
  "console.log('err'); throw new RangeError('bad');",
]

///|
fn build_mjsn_seed(idx : Int) -> Bytes {
  let ns = mjsn_namespaces()
  let det : @js.DeterminismConfig = { now_ms: 1700000000000.0, seed: 42UL }
  let web_globals = idx % 2 == 0
  let s = @js.SandboxSession::new(
    namespaces=ns,
    determinism=Some(det),
    web_globals~,
  )
  if idx < mjsn_seed_scripts.length() {
    let _ = s.start(mjsn_seed_scripts[idx])
  }
  let out = try {
    s.to_bytes()
  } catch {
    @js.JsError(..) => b""
  }
  s.dispose()
  out
}

///|
fn build_msbc_seed(idx : Int) -> Bytes {
  if idx < 0 || idx >= eval_seeds.length() {
    return b""
  }
  let src = eval_seeds[idx]
  try {
    @js.compile_script(src, name="seed\{idx}.js").to_bytes()
  } catch {
    @js.JsError(..) => b""
  }
}

///|
fn build_rx_seed(idx : Int) -> Bytes {
  if idx < 0 || idx >= rx_seeds.length() {
    return b""
  }
  let (b0, b1, pat, inp) = rx_seeds[idx]
  let pat_b = @utf8.encode(pat)
  let inp_b = @utf8.encode(inp)
  let out : Array[Byte] = Array(capacity=3 + pat_b.length() + inp_b.length())
  out.push(b0.to_byte())
  out.push(b1.to_byte())
  for i = 0; i < pat_b.length(); i = i + 1 { out.push(pat_b[i]) }
  out.push(b'\x00')
  for i = 0; i < inp_b.length(); i = i + 1 { out.push(inp_b[i]) }
  Bytes::from_array(out)
}

///|
/// Seed generator helper for `fuzz/libfuzzer/build.sh` (kind: 1=eval, 2=msbc, 3=mjsn, 4=regexp).
#export_name("libfuzz_seed_count")
pub fn libfuzz_seed_count(kind : Int) -> Int {
  match kind {
    1 => eval_seeds.length()
    2 => eval_seeds.length()
    3 => mjsn_seed_scripts.length() + 1
    4 => rx_seeds.length()
    _ => 0
  }
}

///|
#export_name("libfuzz_seed_bytes")
pub fn libfuzz_seed_bytes(kind : Int, idx : Int) -> Bytes {
  match kind {
    1 =>
      if idx >= 0 && idx < eval_seeds.length() {
        @utf8.encode(eval_seeds[idx])
      } else {
        b""
      }
    2 => build_msbc_seed(idx)
    3 => build_mjsn_seed(idx)
    4 => build_rx_seed(idx)
    _ => b""
  }
}
