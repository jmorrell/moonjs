// Target 3 — `MJSN` v1 Live VM Snapshot Deserializer Fuzzer (`SandboxSession::from_bytes`, >= 25,000 cases).
// Combines:
//  1) Surgical 1-2 byte mutations WITH RECOMPUTED VALID CRC32 across 13 rich snapshot scenarios
//     (high acceptance rate into deep validator, `step()`, and `to_bytes()`!)
//  2) Framing-valid adversarial MJSN v1 synthesizer WITH VALID CRC32 (malformed node tags,
//     hidden slot counts/types, extreme `ep.slot`, huge elem indices, baseline patches, jobs!)
//  3) Multi-byte / varint / truncation / splice mutations WITH RECOMPUTED VALID CRC32
//  4) Broken-CRC32, bad magic/version/flags, and pure random bytes
// Whenever `from_bytes` succeeds, ALSO calls `to_bytes()`, `step(...)`, and `to_bytes()`!

///|
fn fuzz_namespaces() -> Map[String, Array[(String, Int)]] {
  Map([
    ("tools", [("approve", 1), ("echo", 1), ("fail", 0)]),
    ("github", [("issues", 1), ("comments", 1)]),
  ])
}

///|
fn build_mjsn_corpus() -> Array[Bytes] {
  let out : Array[Bytes] = []
  let ns = fuzz_namespaces()
  let det : @js.DeterminismConfig = { now_ms: 1700000000000.0, seed: 42UL }

  let sc1 = "const ok = await tools.approve('deploy'); return ok ? 'yes' : 'no';"
  let sc2 =
    #|let count = 0;
    #|const inc = () => ++count;
    #|const cyc = { name: 'root' }; cyc.self = cyc;
    #|const m = new Map([[cyc, 'val'], ['k', 123]]);
    #|const st = new Set([1, 2, cyc]);
    #|console.log('start', count);
    #|async function work(x) { try { return [await github.comments(x), inc()]; } finally { count += 10; } }
    #|const [a, b] = await Promise.all([github.issues('bug'), tools.approve('go')]);
    #|return { a, b, c: await work(1), m: m.get(cyc), sz: st.size };
  let sc3 =
    #|const ab = new ArrayBuffer(16, { maxByteLength: 32 });
    #|const u8 = new Uint8Array(ab); u8.set([1, 2, 3, 4]);
    #|const f64 = new Float64Array(ab);
    #|const dv = new DataView(ab);
    #|const px = new Proxy({ x: 1 }, { get(t, k) { return t[k]; } });
    #|const bf = ((a, b) => a + b).bind(null, 10);
    #|const rx = /abc(\d+)/gi;
    #|const err = new TypeError('boom', { cause: 42 });
    #|const bi = 1234567890123456789012345n;
    #|const gsym = Symbol.for('shared');
    #|const lsym = Symbol('local');
    #|const wm = new WeakMap([[px, 'w']]);
    #|const ws = new WeakSet([px]);
    #|const wr = new WeakRef(px);
    #|const dt = new Date(1700000000000);
    #|const td = Temporal.PlainDate.from('2026-12-28');
    #|const res = await tools.echo(1);
    #|return { res, u0: u8[0], f0: f64[0], dv0: dv.getUint8(0), px: px.x, bf: bf(5), rx: rx.test('abc1'), err: err.message, bi: bi.toString(), gsym: Symbol.keyFor(gsym), wm: wm.get(px), ws: ws.has(px), wr: wr.deref() === px, dt: dt.getTime(), td: td.toString(), s: lsym.description };
  let sc4 =
    #|Object.prototype.fuzzExtra = 7;
    #|class Base { #secret = 42; getSecret() { return this.#secret; } }
    #|class Sub extends Base { #sub = 9; both() { return this.getSecret() + this.#sub; } }
    #|const inst = new Sub();
    #|const acc = { _v: 1, get v() { return this._v; }, set v(x) { this._v = x; } };
    #|const frz = Object.freeze([10, 20, 30]);
    #|const sld = Object.seal([1, 2]);
    #|function* gen(x) { yield x; yield x + 1; }
    #|const it = gen(5); it.next();
    #|const ok = await tools.approve('class');
    #|return [ok, inst.both(), acc.v, frz[1], sld[0], it.next().value, ({}).fuzzExtra];
  let sc5 =
    #|const bn = new Number(42), bs = new String('hi'), bb = new Boolean(false), bbi = Object(9n), bsy = Object(Symbol('b'));
    #|function makeArgs(a, b) { return arguments; }
    #|const ma = makeArgs(10, 20);
    #|const r = await tools.echo(1);
    #|return [r, +bn, '' + bs, Boolean(bb), bbi.valueOf().toString(), bsy.valueOf().description, ma[0], ma[1]];
  let sc6 =
    #|let fin = 0;
    #|async function f() { try { return await tools.approve('fin'); } finally { fin = await tools.echo(99); } }
    #|const v = await f();
    #|return [v, fin];
  let sc7 =
    #|const p1 = tools.approve('r1');
    #|const p2 = tools.echo('r2');
    #|const r = await Promise.race([p1, p2]);
    #|return r;
  let sc8 =
    #|async function* ag() { yield await tools.echo(1); yield await tools.echo(2); }
    #|const it = ag();
    #|const first = await it.next();
    #|return [first.value, (await it.next()).value];
  let sc9 =
    #|Promise.reject(new Error('unhandled-1'));
    #|const sp = []; sp[50] = 'fifty';
    #|const ab = new ArrayBuffer(8); ab.transfer();
    #|const r = await tools.fail();
    #|return [r, sp.length, ab.byteLength];
  let sc10 =
    #|const r1 = Proxy.revocable({ a: 1 }, {});
    #|const r2 = Proxy.revocable({ b: 2 }, {}); r2.revoke();
    #|const v = await tools.approve('px');
    #|return [v, r1.proxy.a];
  let sc11 = "console.log('done'); return { ok: true, n: 42 };"
  let sc12 = "console.log('err'); throw new RangeError('bad');"
  // 14. Live-resumed probe: after resume, exercises Array, TypedArray, DataView, Map/Set/RegExp iterators, Generator, Proxy, Bound, Native, Error!
  let sc14 =
    #|const arr = [1, 2, 3];
    #|const ab = new ArrayBuffer(16, { maxByteLength: 32 });
    #|const ta = new Int32Array(ab); ta[0] = 7;
    #|const dv = new DataView(ab);
    #|const m = new Map([[1, 2], [3, 4]]);
    #|const mit = m.entries();
    #|const rit = 'ababa'.matchAll(/a/g);
    #|const sit = 'hello'[Symbol.iterator]();
    #|const ait = arr[Symbol.iterator]();
    #|const rev = Proxy.revocable({ a: 1 }, {});
    #|function* g() { yield 1; yield 2; }
    #|const git = g(); git.next();
    #|const ok = await tools.approve('probe');
    #|return [ok, arr.length, arr.push(9), ta[0], ta.length, dv.getInt32(0), mit.next().value, rit.next().value, sit.next().value, ait.next().value, rev.proxy.a, git.next().value, Object.keys(arr)];
  let scripts : Array[String] = [
    sc1, sc2, sc3, sc4, sc5, sc6, sc7, sc8, sc9, sc10, sc11, sc12, sc14,
  ]

  for i = 0; i < scripts.length(); i = i + 1 {
    let s = @js.SandboxSession::new(namespaces=ns, determinism=Some(det))
    let _ = s.start(scripts[i])
    try { out.push(s.to_bytes()) } catch { @js.JsError(..) => () }
    s.dispose()
  }

  // 13. Ready snapshot (before start)
  {
    let s = @js.SandboxSession::new(namespaces=ns, determinism=Some(det))
    try { out.push(s.to_bytes()) } catch { @js.JsError(..) => () }
    s.dispose()
  }

  out
}

///|
fn write_u64_le_arr(out : Array[Byte], v : UInt64) -> Unit {
  for i = 0; i < 8; i = i + 1 {
    out.push(((v >> (i * 8)) & 0xFFUL).to_byte())
  }
}

///|
/// Synthesize a framing-valid MJSN v1 snapshot with valid CRC32 and crafted
/// adversarial user nodes (NODE_ENV with huge slot, NODE_WEAK_MAP with entries,
/// NODE_OBJECT with arbitrary class/hidden slot mismatches, NODE_ARRAY_BUFFER,
/// NODE_MAP_SET, NODE_BIGINT, NODE_GENERATOR, baseline patches, jobs)!
fn synth_adversarial_mjsn(rng : Rng) -> Bytes {
  let out : Array[Byte] = [
    b'M', b'J', b'S', b'N', b'\x01',
    b'\x02', // Completed (or Suspended=0)
    b'\x00', b'\x00',
    b'\x00', b'\x00', b'\x00', b'\x00', // CRC placeholder
  ]
  let status_flag = rng.pick_ro([b'\x00', b'\x01', b'\x02', b'\x04', b'\x08'])
  out[5] = status_flag

  // Section 1: String pool (3 strings: "ok", "k", "0")
  write_uleb32(out, 3U)
  write_uleb32(out, 4U)
  write_uleb32(out, 2U); write_uleb32(out, 1U); write_uleb32(out, 1U)
  out.push(b'o'); out.push(b'k'); out.push(b'k'); out.push(b'0')

  // Section 2: Metadata (now_ms, random, next_pid, ns=0, logs=0, unh=0, [term])
  write_u64_le_arr(out, 0x4278_BCE3_B400_0000UL) // 1700000000000.0
  write_u64_le_arr(out, 42UL)
  write_uleb32(out, 1U) // next_promise_id
  write_uleb32(out, 0U) // ns_count = 0
  write_uleb32(out, 0U) // logs = 0
  write_uleb32(out, 0U) // unh = 0
  let sf = status_flag.to_int()
  if (sf & 2) != 0 || (sf & 4) != 0 {
    write_uleb32(out, 0U) // terminal string sid = 0
  }

  // Section 3: Units = 0
  write_uleb32(out, 0U)

  // Section 4: Crafted adversarial user nodes
  let node_kind = rng.next_int(11)
  if node_kind == 0 {
    // Crafted NODE_ENV with arbitrary/extreme ep.slot!
    write_uleb32(out, 1U)
    out.push(b'\x06') // NODE_ENV
    out.push(b'\x00') // oflags
    out.push(b'\x01') // h0 = null
    out.push(b'\x01') // h1 = null
    out.push(b'\x05'); write_uleb32(out, 0U) // h2 = Int(0)
    write_uleb32(out, 1U) // 1 eprop
    out.push(b'\x02'); write_uleb32(out, 1U) // KTAG_POOL_STR sid=1
    let bad_slot = rng.pick_ro([0U, 1U, 64U, 4096U, 65535U, 0x1000_0000U, 0xFFFF_FFFFU])
    write_uleb32(out, bad_slot)
    out.push(b'\x07') // flags = PLAIN
    out.push(b'\x05'); write_uleb32(out, zigzag32(42)) // val = Int(42)
  } else if node_kind == 1 {
    // Crafted NODE_WEAK_MAP with non-empty entry pointing to a NODE_OBJECT!
    write_uleb32(out, 2U)
    out.push(b'\x05'); out.push(b'\x10'); out.push(b'\x00'); out.push(b'\x01')
    write_uleb32(out, 0U); write_uleb32(out, 0U); write_uleb32(out, 0U)
    out.push(b'\x08') // NODE_WEAK_MAP
    out.push(if rng.next_bool() { b'\x01' } else { b'\x00' })
    out.push(b'\x00'); out.push(b'\x01')
    write_uleb32(out, 1U)
    out.push(b'\x0C'); write_uleb32(out, 0U)
    out.push(b'\x05'); write_uleb32(out, zigzag32(7))
    write_uleb32(out, 0U)
  } else if node_kind == 2 {
    // Crafted NODE_GENERATOR with out-of-range func_id!
    write_uleb32(out, 1U)
    out.push(b'\x0A') // NODE_GENERATOR
    out.push(b'\x0A') // hcount = 10 (async fn frame)
    out.push(b'\x00') // oflags
    out.push(b'\x01') // proto = null
    out.push(b'\x04') // gstate = G_AWAIT
    out.push(b'\x00') // gasync = Undef
    out.push(b'\x05'); write_uleb32(out, zigzag32(99)) // gpromise = Int(99) (invalid!)
    out.push(b'\x00') // ghead
    out.push(b'\x00') // gtail
    out.push(b'\x01') // has_frame = 1
    write_uleb32(out, rng.pick_ro([0U, 1U, 99999U, 0xFFFF_FFFFU])) // func_id!
    write_uleb32(out, 0U) // pc_insn
    write_uleb32(out, 0U) // g_input
    write_uleb32(out, 0U) // g_mode
    write_uleb32(out, 5U) // live = 5
    for _r = 0; _r < 5; _r = _r + 1 { out.push(b'\x00') }
    write_uleb32(out, 0U) // handlers = 0
    write_uleb32(out, 0U) // props = 0
  } else if node_kind == 3 {
    // Crafted ArrayBuffer with self-cycle `extra` + TypedArray/DataView with huge offset 1e300!
    write_uleb32(out, 2U)
    // Node 0: NODE_ARRAY_BUFFER (8 bytes), extra = self (Node 0) or undef!
    out.push(b'\x09') // NODE_ARRAY_BUFFER
    let ab_mode = if rng.next_bool() { b'\x00' } else { b'\x01' }
    out.push(ab_mode)
    out.push(b'\x00') // oflags
    out.push(b'\x01') // proto = null
    out.push(b'\x00') // max_dv = undef
    out.push(if rng.next_bool() { b'\x01' } else { b'\x00' }) // shared
    if rng.next_bool() {
      out.push(b'\x0C'); write_uleb32(out, 0U) // extra = self-reference Node 0!
    } else {
      out.push(b'\x00') // extra = undef
    }
    if ab_mode == b'\x00' {
      write_uleb32(out, 8U)
      for _b = 0; _b < 8; _b = _b + 1 { out.push(b'\x41') }
    }
    write_uleb32(out, 0U) // props = 0
    // Node 1: CLASS_TYPED_ARRAY (0x24) or CLASS_DATA_VIEW (0x25) with offset=1e300
    out.push(b'\x05')
    out.push(if rng.next_bool() { b'\x24' } else { b'\x25' })
    out.push(b'\x00')
    out.push(b'\x01')
    write_uleb32(out, 4U)
    out.push(b'\x0C'); write_uleb32(out, 0U) // buf = Node 0
    out.push(b'\x06'); write_u64_le_arr(out, 0x7E37_E43C_8800_759CUL) // off = 1e300
    out.push(b'\x06'); write_u64_le_arr(out, 0x7E37_E43C_8800_759CUL) // len = 1e300
    out.push(b'\x07'); write_uleb32(out, 0U) // Raw48(0) kind=0
    write_uleb32(out, 0U)
    write_uleb32(out, 0U)
  } else if node_kind == 4 {
    // Crafted CLASS_ARRAY (0x11) with NaN length and elem index 0xFFFF_FFFF!
    write_uleb32(out, 1U)
    out.push(b'\x05') // NODE_OBJECT
    out.push(b'\x11') // CLASS_ARRAY
    out.push(b'\x00')
    out.push(b'\x01')
    write_uleb32(out, 1U) // 1 hidden slot: length = NaN!
    out.push(b'\x06'); write_u64_le_arr(out, 0x7FF8_0000_0000_0000UL) // NaN
    write_uleb32(out, 1U) // 1 elem
    write_uleb32(out, rng.pick_ro([0U, 100U, 0xFFFF_FFFEU, 0xFFFF_FFFFU]))
    out.push(b'\x05'); write_uleb32(out, zigzag32(1))
    write_uleb32(out, 0U)
  } else if node_kind == 5 {
    // Crafted NODE_BIGINT with zero/huge/non-canonical limbs (u64 LE)
    write_uleb32(out, 1U)
    out.push(b'\x02') // NODE_BIGINT
    out.push(if rng.next_bool() { b'\x01' } else { b'\x00' })
    let lc = rng.next_range(0, 4)
    write_uleb32(out, lc.reinterpret_as_uint())
    for _j = 0; _j < lc; _j = _j + 1 {
      write_u64_le_arr(out, rng.pick_ro([0UL, 1UL, 0xFFFF_FFFF_FFFF_FFFFUL]))
    }
  } else if node_kind == 6 {
    // Crafted CLASS_NATIVE (0x13) with arbitrary mod/fn_id and minimal hidden slots!
    write_uleb32(out, 1U)
    out.push(b'\x05') // NODE_OBJECT
    out.push(b'\x13') // CLASS_NATIVE
    out.push(b'\x00')
    out.push(b'\x01')
    write_uleb32(out, 2U)
    let raw = rng.next_range(0, 30).to_uint64() |
      (rng.next_range(0, 60).to_uint64() << 12)
    out.push(b'\x07') // VTAG_RAW48
    // write uleb64 of raw
    let mut rv = raw
    while true {
      let b = (rv & 0x7FUL).to_byte()
      rv = rv >> 7
      if rv == 0UL { out.push(b); break } else { out.push((b.to_int() | 0x80).to_byte()) }
    }
    out.push(b'\x0D'); write_uleb32(out, 0U) // name = "ok"
    write_uleb32(out, 0U)
    write_uleb32(out, 0U)
  } else if node_kind == 7 {
    // Crafted real CLASS_* (0x10..0x2F) with mismatched hidden slot types
    write_uleb32(out, 1U)
    out.push(b'\x05')
    let cls = rng.next_range(0x10, 0x2F).to_byte()
    out.push(cls)
    out.push(rng.next_range(0, 15).to_byte())
    out.push(b'\x01')
    let hcnt = rng.next_range(0, 6)
    write_uleb32(out, hcnt.reinterpret_as_uint())
    for _h = 0; _h < hcnt; _h = _h + 1 {
      match rng.next_int(6) {
        0 => out.push(b'\x00')
        1 => out.push(b'\x01')
        2 => { out.push(b'\x05'); write_uleb32(out, zigzag32(rng.next_range(-10, 100))) }
        3 => { out.push(b'\x06'); write_u64_le_arr(out, 0x7E37_E43C_8800_759CUL) }
        4 => { out.push(b'\x0D'); write_uleb32(out, 0U) }
        _ => { out.push(b'\x0C'); write_uleb32(out, 0U) }
      }
    }
    write_uleb32(out, 0U)
    write_uleb32(out, 0U)
  } else if node_kind == 8 {
    // Crafted NODE_MAP_SET with duplicate/exotic keys + props
    write_uleb32(out, 1U)
    out.push(b'\x07')
    out.push(b'\x00') // Map
    out.push(b'\x00'); out.push(b'\x01')
    write_uleb32(out, 5U) // next_ser
    write_uleb32(out, 2U) // 2 entries
    out.push(b'\x05'); write_uleb32(out, 0U); out.push(b'\x05'); write_uleb32(out, 2U); write_uleb32(out, 1U)
    out.push(b'\x05'); write_uleb32(out, 0U); out.push(b'\x05'); write_uleb32(out, 4U); write_uleb32(out, 2U)
    write_uleb32(out, 0U)
  } else if node_kind == 9 {
    // Crafted CLASS_PROMISE (0x26) + JOB_THEN with VTAG_EMPTY!
    write_uleb32(out, 1U)
    out.push(b'\x05'); out.push(b'\x26'); out.push(b'\x00'); out.push(b'\x01')
    write_uleb32(out, 7U)
    out.push(b'\x07'); write_uleb32(out, 0U) // state = pending
    out.push(b'\x00'); out.push(b'\x00'); out.push(b'\x00'); out.push(b'\x02'); out.push(b'\x00')
    out.push(b'\x07'); write_uleb32(out, 0U)
    write_uleb32(out, 0U); write_uleb32(out, 0U)
  } else {
    write_uleb32(out, 0U)
  }

  // Section 5: Baseline patches = 0
  write_uleb32(out, 0U)

  // Section 6: Aux
  write_uleb32(out, 0U) // pending
  if (sf & 1) != 0 {
    out.push(b'\x05'); write_uleb32(out, zigzag32(1))
  }
  write_uleb32(out, 0U) // priv
  write_uleb32(out, 0U) // unh
  if node_kind == 9 && sf == 0 {
    // Inject a JOB_THEN targeting Node 0 (Promise) with jc = VTAG_EMPTY (0x04)!
    write_uleb32(out, 1U) // 1 job
    out.push(b'\x00') // JOB_THEN
    out.push(b'\x0C'); write_uleb32(out, 0U) // ja = Node 0
    out.push(b'\x00') // jb = undef
    out.push(b'\x04') // jc = VTAG_EMPTY!
    out.push(b'\x03') // jd = true
    write_uleb32(out, 0U) // realm 0
  } else {
    write_uleb32(out, 0U) // jobs
  }
  write_uleb32(out, 0U) // sym_reg

  recompute_mjsn_crc32(out)
  Bytes::from_array(out)
}

///|
fn gen_crafted_mjsn(rng : Rng) -> Bytes {
  let buf : Array[Byte] = [b'M', b'J', b'S', b'N', b'\x01']
  let flag = if rng.chance(3, 4) {
    rng.pick_ro([b'\x00', b'\x01', b'\x02', b'\x03', b'\x04', b'\x08'])
  } else {
    rng.next_byte()
  }
  buf.push(flag)
  buf.push(if rng.chance(9, 10) { b'\x00' } else { rng.next_byte() })
  buf.push(if rng.chance(9, 10) { b'\x00' } else { rng.next_byte() })
  buf.push(b'\x00'); buf.push(b'\x00'); buf.push(b'\x00'); buf.push(b'\x00')
  let plen = rng.next_range(0, 512)
  for _i = 0; _i < plen; _i = _i + 1 {
    let r = rng.next_int(10)
    if r < 3 {
      let vi = rng.pick_ro(interesting_varints)
      for j = 0; j < vi.length(); j = j + 1 { buf.push(vi[j]) }
    } else if r < 6 {
      buf.push(rng.pick_ro(interesting_bytes))
    } else {
      buf.push(rng.next_byte())
    }
  }
  if rng.chance(4, 5) {
    recompute_mjsn_crc32(buf)
  }
  Bytes::from_array(buf)
}

///|
fn target3_generate(rng : Rng, corpus : Array[Bytes]) -> Bytes {
  let kind = rng.next_int(100)
  if kind < 45 {
    // Surgical 1-2 byte mutations WITH RECOMPUTED VALID CRC32!
    let b1 = corpus[rng.next_int(corpus.length())]
    let min_off = if rng.chance(1, 15) { 5 } else { 12 }
    let arr = mutate_bytes_surgical(rng, b1, min_off)
    if arr.length() >= 12 {
      arr[0] = b'M'; arr[1] = b'J'; arr[2] = b'S'; arr[3] = b'N'; arr[4] = b'\x01'
      arr[6] = b'\x00'; arr[7] = b'\x00'
      recompute_mjsn_crc32(arr)
    }
    Bytes::from_array(arr)
  } else if kind < 65 {
    // Framing-valid adversarial MJSN synthesizer WITH VALID CRC32!
    synth_adversarial_mjsn(rng)
  } else if kind < 85 {
    // Aggressive multi-byte / varint / truncation / splice WITH RECOMPUTED VALID CRC32!
    let b1 = corpus[rng.next_int(corpus.length())]
    let b2 = corpus[rng.next_int(corpus.length())]
    let min_off = if rng.chance(1, 10) { 5 } else { 12 }
    let arr = mutate_bytes_generic(rng, b1, b2, min_off)
    if arr.length() >= 12 {
      arr[0] = b'M'; arr[1] = b'J'; arr[2] = b'S'; arr[3] = b'N'; arr[4] = b'\x01'
      if rng.chance(9, 10) { arr[6] = b'\x00'; arr[7] = b'\x00' }
      recompute_mjsn_crc32(arr)
    }
    Bytes::from_array(arr)
  } else if kind < 93 {
    // Broken CRC32 / header mutations
    let b1 = corpus[rng.next_int(corpus.length())]
    let b2 = corpus[rng.next_int(corpus.length())]
    Bytes::from_array(mutate_bytes_generic(rng, b1, b2, 0))
  } else if kind < 97 {
    gen_crafted_mjsn(rng)
  } else {
    let len = rng.next_range(0, 512)
    let arr : Array[Byte] = Array(capacity=len)
    for _i = 0; _i < len; _i = _i + 1 { arr.push(rng.next_byte()) }
    Bytes::from_array(arr)
  }
}

///|
fn target3_run_case(
  master_seed : UInt64,
  case_idx : Int,
  corpus : Array[Bytes],
) -> (Bool, Bool, UInt64, Bytes) {
  let rng = Rng::for_case(master_seed, 3, case_idx)
  let blob = target3_generate(rng, corpus)
  let limits : @js.SandboxLimits = if rng.chance(15, 100) {
    {
      max_steps: 25_000UL,
      heap_limit: 96 * 1024,
      max_string_len: 512,
      max_array_len: 64,
      max_pending_promises: 8,
      max_value_depth: 16,
    }
  } else {
    target1_limits()
  }
  let check_ns : Map[String, Array[(String, Int)]]? = if rng.chance(1, 10) {
    Some(fuzz_namespaces())
  } else {
    None
  }
  let t0 = fuzz_now_ns()
  let restored = try {
    Some(
      @js.SandboxSession::from_bytes(
        blob,
        limits~,
        expected_namespaces=check_ns,
      ),
    )
  } catch {
    @js.JsError(..) => None
  }
  let mut stepped = false
  match restored {
    Some(session) => {
      let pending = session.pending_calls()
      let resolutions : Array[@js.HostCallResolution] = []
      for i = 0; i < pending.length(); i = i + 1 {
        let p = pending[i]
        let r = match (case_idx + i) % 4 {
          0 => @js.HostCallResolution::ok(p.promise_id, @js.JsValue::Bool(true))
          1 =>
            @js.HostCallResolution::ok(
              p.promise_id,
              @js.JsValue::Array([
                @js.JsValue::Number(1.0),
                @js.JsValue::Number(2.0),
                @js.JsValue::Number(3.0),
              ]),
            )
          2 =>
            @js.HostCallResolution::ok(
              p.promise_id,
              @js.JsValue::Object(Map([("ok", @js.JsValue::Number(1.0))])),
            )
          _ => @js.HostCallResolution::err(p.promise_id, "fuzz-err")
        }
        resolutions.push(r)
      }
      try { let _ = session.to_bytes() } catch { @js.JsError(..) => () }
      let _ = session.step(resolutions[:])
      stepped = true
      try { let _ = session.to_bytes() } catch { @js.JsError(..) => () }
      session.dispose()
    }
    None => ()
  }
  let elapsed_ns = fuzz_now_ns() - t0
  (restored is Some(_), stepped, elapsed_ns, blob)
}
