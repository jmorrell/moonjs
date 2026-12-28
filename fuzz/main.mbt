// Native Fuzzing Gauntlet CLI driver for `packages/js/`.
// Deterministic PRNG seeds -> every crash, hang, or diff is 100% reproducible by (target, seed, case).

///|
extern "C" fn fuzz_install_crash_handler() -> Unit = "fuzz_install_crash_handler"

///|
extern "C" fn fuzz_set_case(
  target : Int,
  seed : UInt64,
  case_idx : Int,
) -> Unit = "fuzz_set_case"

///|
extern "C" fn fuzz_now_ns() -> UInt64 = "fuzz_now_ns"

///|
extern "C" fn fuzz_rss_bytes() -> UInt64 = "fuzz_rss_bytes"

///|
extern "C" fn fuzz_peak_rss_bytes() -> UInt64 = "fuzz_peak_rss_bytes"

///|
#borrow(data)
extern "C" fn fuzz_write_stdout(data : Bytes) -> Unit = "fuzz_write_stdout"

///|
#borrow(data)
extern "C" fn fuzz_write_stderr(data : Bytes) -> Unit = "fuzz_write_stderr"

///|
fn out_line(s : String) -> Unit {
  fuzz_write_stdout(@utf8.encode(s + "\n"))
}

///|
fn err_line(s : String) -> Unit {
  fuzz_write_stderr(@utf8.encode(s + "\n"))
}

///|
fn parse_u64(s : String, fallback : UInt64) -> UInt64 {
  if s.length() == 0 {
    return fallback
  }
  let mut acc = 0UL
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c < 48 || c > 57 {
      return fallback
    }
    acc = acc * 10UL + (c - 48).to_uint64()
  }
  acc
}

///|
fn parse_int(s : String, fallback : Int) -> Int {
  parse_u64(s, fallback.to_uint64()).to_int()
}

///|
fn fmt_mib(bytes : UInt64) -> String {
  let tenths = bytes * 10UL / (1024UL * 1024UL)
  "\{tenths / 10UL}.\{tenths % 10UL} MiB"
}

///|
fn fmt_ms(ns : UInt64) -> String {
  let tenths = ns / 100_000UL
  "\{tenths / 10UL}.\{tenths % 10UL} ms"
}

///|
fn run_target1(seed : UInt64, start : Int, count : Int) -> Int {
  let spike_limit_ns : UInt64 = 200_000_000UL // 200 ms
  let mut ok_count = 0
  let mut err_count = 0
  let mut spikes = 0
  let mut max_ns = 0UL
  let mut max_case = -1
  let t_start = fuzz_now_ns()
  let rss_start = fuzz_rss_bytes()
  for i = start; i < start + count; i = i + 1 {
    fuzz_set_case(1, seed, i)
    let (ok, ns, src) = target1_run_case(seed, i)
    if ok { ok_count = ok_count + 1 } else { err_count = err_count + 1 }
    if ns > max_ns {
      max_ns = ns
      max_case = i
    }
    if ns > spike_limit_ns {
      spikes = spikes + 1
      let preview = if src.length() > 160 { src[:160].to_owned() + "..." } else { src }
      err_line(
        "SPIKE target=1 seed=\{seed} case=\{i} elapsed=\{fmt_ms(ns)} src=\{json_escape(preview)}",
      )
    }
    if (i - start + 1) % 10000 == 0 {
      out_line(
        "  [T1] \{i - start + 1}/\{count} ok=\{ok_count} err=\{err_count} spikes=\{spikes} max=\{fmt_ms(max_ns)} rss=\{fmt_mib(fuzz_rss_bytes())}",
      )
    }
  }
  let total_ns = fuzz_now_ns() - t_start
  let rss_end = fuzz_rss_bytes()
  out_line(
    "SUMMARY target=1 cases=\{count} ok=\{ok_count} err=\{err_count} spikes=\{spikes} max=\{fmt_ms(max_ns)}(#\{max_case}) wall=\{fmt_ms(total_ns)} rss_start=\{fmt_mib(rss_start)} rss_end=\{fmt_mib(rss_end)} peak_rss=\{fmt_mib(fuzz_peak_rss_bytes())}",
  )
  spikes
}

///|
fn run_target2(seed : UInt64, start : Int, count : Int) -> Int {
  let corpus = build_msbc_corpus()
  out_line("  [T2] Built MSBC seed corpus: \{corpus.length()} valid blobs")
  let spike_limit_ns : UInt64 = 200_000_000UL // 200 ms
  let mut decoded_ok = 0
  let mut exec_ok = 0
  let mut spikes = 0
  let mut max_ns = 0UL
  let mut max_case = -1
  let t_start = fuzz_now_ns()
  let rss_start = fuzz_rss_bytes()
  for i = start; i < start + count; i = i + 1 {
    fuzz_set_case(2, seed, i)
    let (dec, ex, ns, blob) = target2_run_case(seed, i, corpus)
    if dec { decoded_ok = decoded_ok + 1 }
    if ex { exec_ok = exec_ok + 1 }
    if ns > max_ns {
      max_ns = ns
      max_case = i
    }
    if ns > spike_limit_ns {
      spikes = spikes + 1
      err_line(
        "SPIKE target=2 seed=\{seed} case=\{i} elapsed=\{fmt_ms(ns)} hex=\{bytes_to_hex(blob, 64)}",
      )
    }
    if (i - start + 1) % 5000 == 0 {
      out_line(
        "  [T2] \{i - start + 1}/\{count} decoded=\{decoded_ok} exec_ok=\{exec_ok} spikes=\{spikes} max=\{fmt_ms(max_ns)} rss=\{fmt_mib(fuzz_rss_bytes())}",
      )
    }
  }
  let total_ns = fuzz_now_ns() - t_start
  let rss_end = fuzz_rss_bytes()
  out_line(
    "SUMMARY target=2 cases=\{count} decoded=\{decoded_ok} exec_ok=\{exec_ok} spikes=\{spikes} max=\{fmt_ms(max_ns)}(#\{max_case}) wall=\{fmt_ms(total_ns)} rss_start=\{fmt_mib(rss_start)} rss_end=\{fmt_mib(rss_end)} peak_rss=\{fmt_mib(fuzz_peak_rss_bytes())}",
  )
  spikes
}

///|
fn run_target3(seed : UInt64, start : Int, count : Int) -> Int {
  let corpus = build_mjsn_corpus()
  out_line("  [T3] Built MJSN seed corpus: \{corpus.length()} valid snapshots")
  let spike_limit_ns : UInt64 = 200_000_000UL // 200 ms
  let mut restored_ok = 0
  let mut stepped_ok = 0
  let mut spikes = 0
  let mut max_ns = 0UL
  let mut max_case = -1
  let t_start = fuzz_now_ns()
  let rss_start = fuzz_rss_bytes()
  for i = start; i < start + count; i = i + 1 {
    fuzz_set_case(3, seed, i)
    let (res, st, ns, blob) = target3_run_case(seed, i, corpus)
    if res { restored_ok = restored_ok + 1 }
    if st { stepped_ok = stepped_ok + 1 }
    if ns > max_ns {
      max_ns = ns
      max_case = i
    }
    if ns > spike_limit_ns {
      spikes = spikes + 1
      err_line(
        "SPIKE target=3 seed=\{seed} case=\{i} elapsed=\{fmt_ms(ns)} hex=\{bytes_to_hex(blob, 64)}",
      )
    }
    if (i - start + 1) % 5000 == 0 {
      out_line(
        "  [T3] \{i - start + 1}/\{count} restored=\{restored_ok} stepped=\{stepped_ok} spikes=\{spikes} max=\{fmt_ms(max_ns)} rss=\{fmt_mib(fuzz_rss_bytes())}",
      )
    }
  }
  let total_ns = fuzz_now_ns() - t_start
  let rss_end = fuzz_rss_bytes()
  out_line(
    "SUMMARY target=3 cases=\{count} restored=\{restored_ok} stepped=\{stepped_ok} spikes=\{spikes} max=\{fmt_ms(max_ns)}(#\{max_case}) wall=\{fmt_ms(total_ns)} rss_start=\{fmt_mib(rss_start)} rss_end=\{fmt_mib(rss_end)} peak_rss=\{fmt_mib(fuzz_peak_rss_bytes())}",
  )
  spikes
}

///|
fn run_target4(seed : UInt64, start : Int, count : Int) -> Int {
  let spike_limit_ns : UInt64 = 100_000_000UL // 100 ms
  let mut ok_count = 0
  let mut term_count = 0
  let mut err_count = 0
  let mut spikes = 0
  let mut max_ns = 0UL
  let mut max_case = -1
  let t_start = fuzz_now_ns()
  let rss_start = fuzz_rss_bytes()
  for i = start; i < start + count; i = i + 1 {
    fuzz_set_case(4, seed, i)
    let (ok, term, ns, code) = target4_run_case(seed, i)
    if ok {
      ok_count = ok_count + 1
    } else if term {
      term_count = term_count + 1
    } else {
      err_count = err_count + 1
    }
    if ns > max_ns {
      max_ns = ns
      max_case = i
    }
    if ns > spike_limit_ns {
      spikes = spikes + 1
      err_line(
        "SPIKE target=4 seed=\{seed} case=\{i} elapsed=\{fmt_ms(ns)} code=\{json_escape(code)}",
      )
    }
    if (i - start + 1) % 5000 == 0 {
      out_line(
        "  [T4] \{i - start + 1}/\{count} ok=\{ok_count} term=\{term_count} syn_err=\{err_count} spikes=\{spikes} max=\{fmt_ms(max_ns)} rss=\{fmt_mib(fuzz_rss_bytes())}",
      )
    }
  }
  let total_ns = fuzz_now_ns() - t_start
  let rss_end = fuzz_rss_bytes()
  out_line(
    "SUMMARY target=4 cases=\{count} ok=\{ok_count} term=\{term_count} err=\{err_count} spikes=\{spikes} max=\{fmt_ms(max_ns)}(#\{max_case}) wall=\{fmt_ms(total_ns)} rss_start=\{fmt_mib(rss_start)} rss_end=\{fmt_mib(rss_end)} peak_rss=\{fmt_mib(fuzz_peak_rss_bytes())}",
  )
  spikes
}

///|
fn run_target5_emit(seed : UInt64, start : Int, count : Int) -> Unit {
  let mut max_ns = 0UL
  let t_start = fuzz_now_ns()
  for i = start; i < start + count; i = i + 1 {
    fuzz_set_case(5, seed, i)
    let (code, out, ns) = target5_run_case(seed, i)
    if ns > max_ns { max_ns = ns }
    out_line("DIFF\t\{i}\t\{json_escape(code)}\t\{json_escape(out)}")
  }
  let total_ns = fuzz_now_ns() - t_start
  err_line(
    "SUMMARY target=5 cases=\{count} max=\{fmt_ms(max_ns)} wall=\{fmt_ms(total_ns)} peak_rss=\{fmt_mib(fuzz_peak_rss_bytes())}",
  )
}

///|
fn run_repro(target : Int, seed : UInt64, case_idx : Int, dump_only : Bool) -> Unit {
  fuzz_set_case(target, seed, case_idx)
  match target {
    1 => {
      let rng = Rng::for_case(seed, 1, case_idx)
      let (src, mode) = target1_generate(rng)
      out_line("TARGET=1 SEED=\{seed} CASE=\{case_idx} MODE=\{mode}")
      out_line("SOURCE:\n\{src}")
      if !dump_only {
        let (ok, ns, _) = target1_run_case(seed, case_idx)
        out_line("RESULT ok=\{ok} elapsed=\{fmt_ms(ns)}")
      }
    }
    2 => {
      let corpus = build_msbc_corpus()
      let rng = Rng::for_case(seed, 2, case_idx)
      let blob = target2_generate(rng, corpus)
      out_line("TARGET=2 SEED=\{seed} CASE=\{case_idx} LEN=\{blob.length()}")
      out_line("HEX: \{bytes_to_hex(blob, 512)}")
      if !dump_only {
        let (dec, ex, ns, _) = target2_run_case(seed, case_idx, corpus)
        out_line("RESULT decoded=\{dec} exec_ok=\{ex} elapsed=\{fmt_ms(ns)}")
      }
    }
    3 => {
      let corpus = build_mjsn_corpus()
      let rng = Rng::for_case(seed, 3, case_idx)
      let blob = target3_generate(rng, corpus)
      out_line("TARGET=3 SEED=\{seed} CASE=\{case_idx} LEN=\{blob.length()}")
      out_line("HEX: \{bytes_to_hex(blob, 512)}")
      if !dump_only {
        let (res, st, ns, _) = target3_run_case(seed, case_idx, corpus)
        out_line("RESULT restored=\{res} stepped=\{st} elapsed=\{fmt_ms(ns)}")
      }
    }
    4 => {
      let rng = Rng::for_case(seed, 4, case_idx)
      let (pat, flags, inp, mid) = target4_generate(rng)
      let code = target4_build_code(pat, flags, inp, mid)
      out_line("TARGET=4 SEED=\{seed} CASE=\{case_idx}")
      out_line("CODE: \{code}")
      if !dump_only {
        let (ok, term, ns, _) = target4_run_case(seed, case_idx)
        out_line("RESULT ok=\{ok} terminated=\{term} elapsed=\{fmt_ms(ns)}")
      }
    }
    5 => {
      let (code, out, ns) = target5_run_case(seed, case_idx)
      out_line("TARGET=5 SEED=\{seed} CASE=\{case_idx} elapsed=\{fmt_ms(ns)}")
      out_line("CODE:\n\{code}")
      out_line("OUT: \{out}")
    }
    _ => err_line("Unknown target: \{target}")
  }
}

///|
fn main {
  fuzz_install_crash_handler()
  let args = @env.args()
  if args.length() < 2 {
    out_line(
      "usage: moonjs_fuzz --all [--seed N] | --target <1..4> [--seed N] [--count N] [--start N] | --diff [--seed N] [--count N] | --repro <target> <seed> <case> | --dump <target> <seed> <case>",
    )
    return
  }
  let cmd = args[1]
  if cmd == "--repro" || cmd == "--dump" {
    if args.length() < 5 {
      err_line("usage: --repro|--dump <target> <seed> <case>")
      return
    }
    let t = parse_int(args[2], 1)
    let seed = parse_u64(args[3], 20261228UL)
    let c = parse_int(args[4], 0)
    run_repro(t, seed, c, cmd == "--dump")
    return
  }
  let mut seed : UInt64 = 20261228UL
  let mut target = 0
  let mut count = -1
  let mut start = 0
  let mut diff_mode = false
  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if a == "--all" {
      target = 0
      i = i + 1
    } else if a == "--diff" {
      diff_mode = true
      i = i + 1
    } else if a == "--target" && i + 1 < args.length() {
      target = parse_int(args[i + 1], 1)
      i = i + 2
    } else if a == "--seed" && i + 1 < args.length() {
      seed = parse_u64(args[i + 1], seed)
      i = i + 2
    } else if a == "--count" && i + 1 < args.length() {
      count = parse_int(args[i + 1], -1)
      i = i + 2
    } else if a == "--start" && i + 1 < args.length() {
      start = parse_int(args[i + 1], 0)
      i = i + 2
    } else {
      i = i + 1
    }
  }
  if diff_mode {
    let n = if count > 0 { count } else { 2_500 }
    run_target5_emit(seed, start, n)
    return
  }
  if target == 0 {
    out_line("=== MoonJS Native Fuzzing Gauntlet (seed=\{seed}) ===")
    let s1 = run_target1(seed, 0, if count > 0 { count } else { 40_000 })
    let s2 = run_target2(seed, 0, if count > 0 { count } else { 25_000 })
    let s3 = run_target3(seed, 0, if count > 0 { count } else { 25_000 })
    let s4 = run_target4(seed, 0, if count > 0 { count } else { 15_000 })
    out_line(
      "=== GAUNTLET COMPLETE: total_spikes=\{s1 + s2 + s3 + s4} peak_rss=\{fmt_mib(fuzz_peak_rss_bytes())} ===",
    )
    return
  }
  match target {
    1 => { let _ = run_target1(seed, start, if count > 0 { count } else { 40_000 }) }
    2 => { let _ = run_target2(seed, start, if count > 0 { count } else { 25_000 }) }
    3 => { let _ = run_target3(seed, start, if count > 0 { count } else { 25_000 }) }
    4 => { let _ = run_target4(seed, start, if count > 0 { count } else { 15_000 }) }
    _ => err_line("Unknown target: \{target}")
  }
}
