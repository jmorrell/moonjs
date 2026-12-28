// Pure-data WinterCG Web Globals installed when `web_globals = true`:
// - URL & URLSearchParams (WHATWG parsing, live searchParams sync, iterators)
// - TextEncoder & TextDecoder (UTF-8 encode, encodeInto, decode, fatal, ignoreBOM)
// - atob & btoa (WHATWG forgiving-base64 & Latin-1 validation)
// - AbortController & AbortSignal (abort, reason, throwIfAborted, AbortSignal.abort/any, events)
// - queueMicrotask (bounded by maxPendingPromises via VM JOB_CALL)
// - console (log, info, warn, error, debug captured into rt.logs; zero host stdout leakage)
// Note: structuredClone is implemented in `typed_clone.mbt` and gated alongside `web_globals`.

///|
const P_URL : UInt32 = 140U

///|
const P_URL_SEARCH_PARAMS : UInt32 = 141U

///|
const P_URL_SP_ITERATOR : UInt32 = 142U

///|
const P_TEXT_ENCODER : UInt32 = 143U

///|
const P_TEXT_DECODER : UInt32 = 144U

///|
const P_ABORT_CONTROLLER : UInt32 = 145U

///|
const P_ABORT_SIGNAL : UInt32 = 146U

///|
const STATE_URL : UInt32 = 200U

///|
const STATE_URL_SEARCH_PARAMS : UInt32 = 201U

///|
const STATE_URL_SP_ITERATOR : UInt32 = 202U

///|
const STATE_TEXT_ENCODER : UInt32 = 203U

///|
const STATE_TEXT_DECODER : UInt32 = 204U

///|
const STATE_ABORT_CONTROLLER : UInt32 = 205U

///|
const STATE_ABORT_SIGNAL : UInt32 = 206U

///|
const MAX_RT_LOGS : Int = 1024

///|
const MAX_RT_LOG_LINE_LEN : Int = 16384

///|
fn Runtime::install_web_globals(self : Runtime) -> Unit {
  let m = self.add_mod({ f: web_dispatch })
  let obj_proto = self.proto(P_OBJECT)

  // console (log, info, warn, error, debug)
  let console_obj = self.new_object()
  self.set_tag(console_obj, "console")
  self.install(console_obj, m, [
    def_method("log", 0U),
    def_method("info", 1U),
    def_method("warn", 2U),
    def_method("error", 3U),
    def_method("debug", 4U),
  ])
  self.define_global("console", console_obj)

  // queueMicrotask, btoa, atob
  self.define_global("queueMicrotask", self.new_native(m, 10U, "queueMicrotask", 1U))
  self.define_global("btoa", self.new_native(m, 11U, "btoa", 1U))
  self.define_global("atob", self.new_native(m, 12U, "atob", 1U))

  // TextEncoder
  let te_proto = self.new_object_with(obj_proto, CLASS_OBJECT, 0U)
  self.set_intrinsic(P_TEXT_ENCODER, te_proto)
  self.set_tag(te_proto, "TextEncoder")
  let te_ctor = self.new_ctor(m, 20U, "TextEncoder", 0U, te_proto)
  self.install(te_proto, m, [
    def_getter("encoding", 21U, flags=ENUMERABLE | CONFIGURABLE),
    def_method("encode", 22U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("encodeInto", 23U, len=2U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
  ])
  self.define_global("TextEncoder", te_ctor)

  // TextDecoder
  let td_proto = self.new_object_with(obj_proto, CLASS_OBJECT, 0U)
  self.set_intrinsic(P_TEXT_DECODER, td_proto)
  self.set_tag(td_proto, "TextDecoder")
  let td_ctor = self.new_ctor(m, 30U, "TextDecoder", 0U, td_proto)
  self.install(td_proto, m, [
    def_getter("encoding", 31U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("fatal", 32U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("ignoreBOM", 33U, flags=ENUMERABLE | CONFIGURABLE),
    def_method("decode", 34U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
  ])
  self.define_global("TextDecoder", td_ctor)

  // URL
  let url_proto = self.new_object_with(obj_proto, CLASS_OBJECT, 0U)
  self.set_intrinsic(P_URL, url_proto)
  self.set_tag(url_proto, "URL")
  let url_ctor = self.new_ctor(m, 40U, "URL", 1U, url_proto)
  self.install(url_ctor, m, [
    def_method("canParse", 41U, len=1U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("parse", 42U, len=1U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
  ])
  self.install(url_proto, m, [
    def_getter("href", 43U, flags=ENUMERABLE | CONFIGURABLE),
    def_setter("href", 55U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("origin", 44U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("protocol", 45U, flags=ENUMERABLE | CONFIGURABLE),
    def_setter("protocol", 56U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("username", 46U, flags=ENUMERABLE | CONFIGURABLE),
    def_setter("username", 57U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("password", 47U, flags=ENUMERABLE | CONFIGURABLE),
    def_setter("password", 58U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("host", 48U, flags=ENUMERABLE | CONFIGURABLE),
    def_setter("host", 59U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("hostname", 49U, flags=ENUMERABLE | CONFIGURABLE),
    def_setter("hostname", 60U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("port", 50U, flags=ENUMERABLE | CONFIGURABLE),
    def_setter("port", 61U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("pathname", 51U, flags=ENUMERABLE | CONFIGURABLE),
    def_setter("pathname", 62U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("search", 52U, flags=ENUMERABLE | CONFIGURABLE),
    def_setter("search", 63U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("searchParams", 53U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("hash", 54U, flags=ENUMERABLE | CONFIGURABLE),
    def_setter("hash", 64U, flags=ENUMERABLE | CONFIGURABLE),
    def_method("toString", 65U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("toJSON", 65U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
  ])
  self.define_global("URL", url_ctor)

  // URLSearchParams + Iterator
  let sp_proto = self.new_object_with(obj_proto, CLASS_OBJECT, 0U)
  self.set_intrinsic(P_URL_SEARCH_PARAMS, sp_proto)
  self.set_tag(sp_proto, "URLSearchParams")
  let sp_ctor = self.new_ctor(m, 70U, "URLSearchParams", 0U, sp_proto)
  self.install(sp_proto, m, [
    def_getter("size", 71U, flags=ENUMERABLE | CONFIGURABLE),
    def_method("append", 72U, len=2U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("delete", 73U, len=1U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("get", 74U, len=1U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("getAll", 75U, len=1U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("has", 76U, len=1U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("set", 77U, len=2U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("sort", 78U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("toString", 79U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("forEach", 80U, len=1U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("entries", 81U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("keys", 82U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("values", 83U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
  ])
  let entries_fn = try {
    self.get_str(sp_proto, "entries")
  } catch {
    _ => val_undefined
  }
  self.define_flags(sp_proto, sym_at_iterator, entries_fn, HIDDEN)
  self.define_global("URLSearchParams", sp_ctor)

  let sp_iter_proto = self.new_object_with(self.proto(P_ITERATOR), CLASS_OBJECT, 0U)
  self.set_intrinsic(P_URL_SP_ITERATOR, sp_iter_proto)
  self.set_tag(sp_iter_proto, "URLSearchParams Iterator")
  self.install(sp_iter_proto, m, [def_method("next", 84U)])

  // AbortController
  let ac_proto = self.new_object_with(obj_proto, CLASS_OBJECT, 0U)
  self.set_intrinsic(P_ABORT_CONTROLLER, ac_proto)
  self.set_tag(ac_proto, "AbortController")
  let ac_ctor = self.new_ctor(m, 90U, "AbortController", 0U, ac_proto)
  self.install(ac_proto, m, [
    def_getter("signal", 91U, flags=ENUMERABLE | CONFIGURABLE),
    def_method("abort", 92U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
  ])
  self.define_global("AbortController", ac_ctor)

  // AbortSignal
  let as_proto = self.new_object_with(obj_proto, CLASS_OBJECT, 0U)
  self.set_intrinsic(P_ABORT_SIGNAL, as_proto)
  self.set_tag(as_proto, "AbortSignal")
  let as_ctor = self.new_ctor(m, 100U, "AbortSignal", 0U, as_proto)
  self.install(as_ctor, m, [
    def_method("abort", 101U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("any", 102U, len=1U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
  ])
  self.install(as_proto, m, [
    def_getter("aborted", 103U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("reason", 104U, flags=ENUMERABLE | CONFIGURABLE),
    def_getter("onabort", 105U, flags=ENUMERABLE | CONFIGURABLE),
    def_setter("onabort", 106U, flags=ENUMERABLE | CONFIGURABLE),
    def_method("throwIfAborted", 107U, len=0U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("addEventListener", 108U, len=2U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("removeEventListener", 109U, len=2U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
    def_method("dispatchEvent", 110U, len=1U, flags=WRITABLE | ENUMERABLE | CONFIGURABLE),
  ])
  self.define_global("AbortSignal", as_ctor)
}

///|
fn Runtime::named_dom_error(
  self : Runtime,
  name : String,
  message : String,
) -> Value {
  let err = self.new_error(P_ERROR, message)
  self.define_flags(err, sym_name, self.str(name), HIDDEN)
  err
}

///|
fn web_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let a : Args = { base, argc }
  let res = try {
    if id < 5U {
      rt.web_console_call(a)
    } else if id == 10U {
      rt.web_queue_microtask(a)
    } else if id == 11U {
      rt.web_btoa(a)
    } else if id == 12U {
      rt.web_atob(a)
    } else if id >= 20U && id <= 23U {
      rt.web_text_encoder(id, a)
    } else if id >= 30U && id <= 34U {
      rt.web_text_decoder(id, a)
    } else if id >= 40U && id <= 65U {
      rt.web_url_call(id, a)
    } else if id >= 70U && id <= 84U {
      rt.web_sp_call(id, a)
    } else if id >= 90U && id <= 92U {
      rt.web_abort_controller(id, a)
    } else {
      rt.web_abort_signal(id, a)
    }
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = res
  true
}

// ============================================================================
// console (captured into rt.logs; zero host stdout leakage)
// ============================================================================

///|
fn Runtime::format_console_arg(self : Runtime, v : Value) -> String {
  if v.is_string() {
    return self.str_prefix(v, MAX_RT_LOG_LINE_LEN)
  }
  if v.is_object() {
    let json_res : Value? = try {
      Some(self.json_stringify(v, val_undefined, val_undefined))
    } catch {
      _ => None
    }
    match json_res {
      Some(jv) =>
        if jv.is_string() {
          return self.str_prefix(jv, MAX_RT_LOG_LINE_LEN)
        }
      None => ()
    }
  }
  let s : String? = try {
    Some(self.to_text(v))
  } catch {
    _ => None
  }
  match s {
    Some(text) => trunc_str(text, MAX_RT_LOG_LINE_LEN)
    None => "[Object]"
  }
}

///|
fn Runtime::web_console_call(self : Runtime, a : Args) -> Value raise Throw {
  self.poll()
  if self.logs.length() < MAX_RT_LOGS {
    let sb = StringBuilder()
    let mut cur_len = 0
    let max_args = if a.argc > 64U { 64U } else { a.argc }
    for i = 0U; i < max_args; i = i + 1U {
      if i > 0U {
        if cur_len >= MAX_RT_LOG_LINE_LEN {
          break
        }
        sb.write_char(' ')
        cur_len = cur_len + 1
      }
      let part = self.format_console_arg(self.arg(a, i))
      if self.terminated {
        raise self.range_error(self.termination_reason)
      }
      if cur_len + part.length() > MAX_RT_LOG_LINE_LEN {
        let rem = MAX_RT_LOG_LINE_LEN - cur_len
        if rem > 0 {
          sb.write_string(trunc_str(part, rem))
        }
        break
      }
      sb.write_string(part)
      cur_len = cur_len + part.length()
    }
    self.logs.push(sb.to_string())
  }
  val_undefined
}

///|
/// Return the number of captured `console` log lines.
pub fn Runtime::log_count(self : Runtime) -> Int {
  self.logs.length()
}

///|
/// Return captured `console` output lines starting at index `start`.
pub fn Runtime::logs_since(self : Runtime, start : Int) -> Array[String] {
  let s = if start < 0 { 0 } else { start }
  let len = self.logs.length()
  if s >= len {
    return []
  }
  let out : Array[String] = Array(capacity=len - s)
  for i = s; i < len; i = i + 1 {
    out.push(self.logs[i])
  }
  out
}

///|
/// Return a copy of captured `console` output lines.
pub fn Runtime::logs(self : Runtime) -> Array[String] {
  self.logs_since(0)
}

///|
/// Clear captured `console` output lines.
pub fn Runtime::clear_logs(self : Runtime) -> Unit {
  self.logs.clear()
}

///|
/// Return captured `console` lines and clear the internal log buffer.
pub fn Runtime::take_logs(self : Runtime) -> Array[String] {
  let out = self.logs()
  self.logs.clear()
  out
}

// ============================================================================
// queueMicrotask
// ============================================================================

///|
fn Runtime::web_queue_microtask(self : Runtime, a : Args) -> Value raise Throw {
  if a.argc == 0U {
    raise self.type_error("queueMicrotask requires a callback function")
  }
  let cb = self.arg(a, 0U)
  if !self.is_callable(cb) {
    raise self.type_error("queueMicrotask callback must be a function")
  }
  self.check_job_capacity(1)
  self.jobs.push({
    kind: JOB_CALL,
    a: cb,
    b: val_undefined,
    c: val_undefined,
    d: val_undefined,
    realm: self.realm,
  })
  val_undefined
}

// ============================================================================
// btoa / atob (WHATWG Latin-1 & forgiving-base64)
// ============================================================================

///|
fn Runtime::web_btoa(self : Runtime, a : Args) -> Value raise Throw {
  if a.argc == 0U {
    raise self.type_error("btoa requires 1 argument")
  }
  let s = self.to_string(self.arg(a, 0U))
  let chars = self.chars(s)
  let len = u32i(chars.len)
  let out_len = ((len + 2) / 3).to_uint64() * 4UL
  self.check_string_len(out_len, false)
  let out : Array[Byte] = Array(capacity=out_len.to_int())
  let mut i = 0
  while i < len {
    let b0 = self.unit(chars, i2u32(i))
    if b0 > 0xFFU {
      raise Throw(
        self.named_dom_error(
          "InvalidCharacterError",
          "The string to be encoded contains characters outside of the Latin1 range",
        ),
      )
    }
    let has1 = i + 1 < len
    let has2 = i + 2 < len
    let b1 = if has1 { self.unit(chars, i2u32(i + 1)) } else { 0U }
    let b2 = if has2 { self.unit(chars, i2u32(i + 2)) } else { 0U }
    if b1 > 0xFFU || b2 > 0xFFU {
      raise Throw(
        self.named_dom_error(
          "InvalidCharacterError",
          "The string to be encoded contains characters outside of the Latin1 range",
        ),
      )
    }
    let n = (b0 << 16) | (b1 << 8) | b2
    out.push(b64_std_chars[u32i((n >> 18) & 63U)])
    out.push(b64_std_chars[u32i((n >> 12) & 63U)])
    out.push(if has1 { b64_std_chars[u32i((n >> 6) & 63U)] } else { b'=' })
    out.push(if has2 { b64_std_chars[u32i(n & 63U)] } else { b'=' })
    i = i + 3
    if (i & 1023) < 3 {
      self.poll_work(128UL)
    }
  }
  self.str_latin1(out)
}

///|
fn Runtime::web_atob(self : Runtime, a : Args) -> Value raise Throw {
  if a.argc == 0U {
    raise self.type_error("atob requires 1 argument")
  }
  let s = self.to_string(self.arg(a, 0U))
  let chars = self.chars(s)
  let len = u32i(chars.len)
  let clean : Array[UInt32] = Array(capacity=len)
  for i = 0; i < len; i = i + 1 {
    let c = self.unit(chars, i2u32(i))
    if c == 9U || c == 10U || c == 12U || c == 13U || c == 32U {
      continue
    }
    clean.push(c)
    if (i & 1023) == 1023 {
      self.poll_work(128UL)
    }
  }
  let mut n = clean.length()
  if n % 4 == 0 {
    if n > 0 && clean[n - 1] == 61U {
      n = n - 1
      if n > 0 && clean[n - 1] == 61U {
        n = n - 1
      }
    }
  }
  if n % 4 == 1 {
    raise Throw(
      self.named_dom_error(
        "InvalidCharacterError",
        "The string to be decoded is not correctly encoded",
      ),
    )
  }
  let out_cap = (n * 3) / 4
  self.check_string_len(out_cap.to_uint64(), false)
  let out : Array[Byte] = Array(capacity=out_cap)
  let mut acc = 0U
  let mut bits = 0
  for i = 0; i < n; i = i + 1 {
    match b64_sextet(clean[i], false) {
      Some(v) => {
        acc = (acc << 6) | v
        bits = bits + 6
        if bits >= 8 {
          bits = bits - 8
          out.push(((acc >> bits) & 0xFFU).to_byte())
        }
      }
      None =>
        raise Throw(
          self.named_dom_error(
            "InvalidCharacterError",
            "The string to be decoded is not correctly encoded",
          ),
        )
    }
    if (i & 1023) == 1023 {
      self.poll_work(128UL)
    }
  }
  self.str_latin1(out)
}

// ============================================================================
// TextEncoder & TextDecoder (WHATWG UTF-8)
// ============================================================================

///|
fn push_utf8_cp(out : Array[Byte], cp : UInt32) -> Unit {
  if cp <= 0x7FU {
    out.push(cp.to_byte())
  } else if cp <= 0x7FFU {
    out.push((0xC0U | (cp >> 6)).to_byte())
    out.push((0x80U | (cp & 0x3FU)).to_byte())
  } else if cp <= 0xFFFFU {
    out.push((0xE0U | (cp >> 12)).to_byte())
    out.push((0x80U | ((cp >> 6) & 0x3FU)).to_byte())
    out.push((0x80U | (cp & 0x3FU)).to_byte())
  } else {
    out.push((0xF0U | (cp >> 18)).to_byte())
    out.push((0x80U | ((cp >> 12) & 0x3FU)).to_byte())
    out.push((0x80U | ((cp >> 6) & 0x3FU)).to_byte())
    out.push((0x80U | (cp & 0x3FU)).to_byte())
  }
}

///|
fn Runtime::web_text_encoder(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  if id == 20U {
    if self.new_target.is_undefined() {
      raise self.type_error("Class constructor TextEncoder cannot be invoked without 'new'")
    }
    let proto = self.proto_from_new_target(P_TEXT_ENCODER)
    return self.new_state_object(proto, STATE_TEXT_ENCODER, [])
  }
  let this = self.this_val(a)
  if !self.is_state(this, STATE_TEXT_ENCODER) {
    raise self.type_error("Illegal invocation")
  }
  if id == 21U {
    return self.str("utf-8")
  }
  if id == 22U {
    // encode(input = "")
    let arg0 = self.arg(a, 0U)
    let sv = if arg0.is_undefined() { empty_string } else { self.to_string(arg0) }
    let chars = self.chars(sv)
    let len = chars.len
    let max_out = len.to_uint64() * 3UL
    let max_arr = self.max_allowed_array_len()
    let avail = if self.heap_limit > self.buffer_bytes {
      self.heap_limit - self.buffer_bytes
    } else {
      0UL
    }
    let hard_cap = if max_arr < avail { max_arr } else { avail }
    if len.to_uint64() > hard_cap {
      self.check_array_len(len.to_uint64())
      self.check_buffer_size(len.to_uint64())
      raise self.range_error("Array length exceeds sandbox limit")
    }
    let init_cap = if max_out < 65536UL {
      max_out.to_int()
    } else if len.to_uint64() < 65536UL {
      u32i(len)
    } else {
      65536
    }
    let out : Array[Byte] = Array(capacity=init_cap)
    let mut i = 0U
    while i < len {
      let cu = self.unit(chars, i)
      if cu < 0x80U {
        out.push(cu.to_byte())
        i = i + 1U
      } else if cu >= 0xD800U && cu <= 0xDBFFU && i + 1U < len {
        let lo = self.unit(chars, i + 1U)
        if lo >= 0xDC00U && lo <= 0xDFFFU {
          let cp = 0x10000U + ((cu - 0xD800U) << 10) + (lo - 0xDC00U)
          push_utf8_cp(out, cp)
          i = i + 2U
        } else {
          push_utf8_cp(out, 0xFFFDU)
          i = i + 1U
        }
      } else if cu >= 0xD800U && cu <= 0xDFFFU {
        push_utf8_cp(out, 0xFFFDU)
        i = i + 1U
      } else {
        push_utf8_cp(out, cu)
        i = i + 1U
      }
      if out.length().to_uint64() > hard_cap {
        self.check_array_len(out.length().to_uint64())
        self.check_buffer_size(out.length().to_uint64())
        raise self.range_error("Array length exceeds sandbox limit")
      }
      if (i & 1023U) == 0U {
        self.poll_work(128UL)
      }
    }
    let blen = out.length().to_uint64()
    self.check_array_len(blen)
    let res = self.typed_alloc(self.proto(P_INT8_ARRAY + 1U), 1U, blen)
    let bidx = u32i(self.hidden(self.hidden(res, 0U), 0U).ix())
    let dst = self.buffers[bidx]
    for j = 0; j < out.length(); j = j + 1 {
      dst[j] = out[j]
      if (j & 1023) == 1023 {
        self.poll_work(128UL)
      }
    }
    return res
  }
  // id == 23U: encodeInto(source, destination)
  let src_arg = self.arg(a, 0U)
  let dst_arg = self.arg(a, 1U)
  if self.class_of(dst_arg) != CLASS_TYPED_ARRAY ||
    self.hidden(dst_arg, 3U).ix() != 1U {
    raise self.type_error("TextEncoder.encodeInto destination must be a Uint8Array")
  }
  if self.immutable_view(dst_arg) {
    raise self.type_error("Destination Uint8Array is immutable")
  }
  let sv = if src_arg.is_undefined() {
    empty_string
  } else {
    self.to_string(src_arg)
  }
  let span = match self.view_span(dst_arg) {
    Some(s) => s
    None => raise self.type_error("Destination Uint8Array buffer is detached")
  }
  let chars = self.chars(sv)
  let len = chars.len
  let dst = self.buffers[u32i(span.index)]
  let off = span.off.to_int()
  let cap = span.bytes.to_int()
  let mut i = 0U
  let mut written = 0
  while i < len {
    let cu = self.unit(chars, i)
    let mut cp = cu
    let mut step = 1U
    if cu >= 0xD800U && cu <= 0xDBFFU && i + 1U < len {
      let lo = self.unit(chars, i + 1U)
      if lo >= 0xDC00U && lo <= 0xDFFFU {
        cp = 0x10000U + ((cu - 0xD800U) << 10) + (lo - 0xDC00U)
        step = 2U
      } else {
        cp = 0xFFFDU
      }
    } else if cu >= 0xD800U && cu <= 0xDFFFU {
      cp = 0xFFFDU
    }
    let need = if cp <= 0x7FU {
      1
    } else if cp <= 0x7FFU {
      2
    } else if cp <= 0xFFFFU {
      3
    } else {
      4
    }
    if written + need > cap {
      break
    }
    if need == 1 {
      dst[off + written] = cp.to_byte()
    } else if need == 2 {
      dst[off + written] = (0xC0U | (cp >> 6)).to_byte()
      dst[off + written + 1] = (0x80U | (cp & 0x3FU)).to_byte()
    } else if need == 3 {
      dst[off + written] = (0xE0U | (cp >> 12)).to_byte()
      dst[off + written + 1] = (0x80U | ((cp >> 6) & 0x3FU)).to_byte()
      dst[off + written + 2] = (0x80U | (cp & 0x3FU)).to_byte()
    } else {
      dst[off + written] = (0xF0U | (cp >> 18)).to_byte()
      dst[off + written + 1] = (0x80U | ((cp >> 12) & 0x3FU)).to_byte()
      dst[off + written + 2] = (0x80U | ((cp >> 6) & 0x3FU)).to_byte()
      dst[off + written + 3] = (0x80U | (cp & 0x3FU)).to_byte()
    }
    written = written + need
    i = i + step
    if (i & 1023U) == 0U {
      self.poll_work(128UL)
    }
  }
  let res = self.new_object()
  self.define_prop(res, self.key("read"), Value::uint(i.to_uint64()))
  self.define_prop(res, self.key("written"), Value::uint(written.to_uint64()))
  res
}

///|
fn is_utf8_label(raw : String) -> Bool {
  let s = web_ascii_lower(raw.trim().to_owned())
  s == "utf-8" ||
  s == "utf8" ||
  s == "unicode-1-1-utf-8" ||
  s == "unicode11utf8" ||
  s == "unicode20utf8" ||
  s == "x-unicode20utf8"
}

///|
fn Runtime::web_text_decoder(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  if id == 30U {
    if self.new_target.is_undefined() {
      raise self.type_error("Class constructor TextDecoder cannot be invoked without 'new'")
    }
    let label_arg = self.arg(a, 0U)
    let label = if label_arg.is_undefined() {
      "utf-8"
    } else {
      self.to_text(label_arg)
    }
    if !is_utf8_label(label) {
      raise self.range_error("The encoding label provided ('\{label}') is invalid")
    }
    let mut fatal = false
    let mut ignore_bom = false
    let opts = self.arg(a, 1U)
    if !opts.is_undefined() {
      if !opts.is_object() {
        raise self.type_error("TextDecoder options must be an object")
      }
      fatal = self.truthy(self.get_str(opts, "fatal"))
      ignore_bom = self.truthy(self.get_str(opts, "ignoreBOM"))
    }
    let proto = self.proto_from_new_target(P_TEXT_DECODER)
    return self.new_state_object(proto, STATE_TEXT_DECODER, [
      Value::bool(fatal),
      Value::bool(ignore_bom),
      val_false,
      Value::int(0),
    ])
  }
  let this = self.this_val(a)
  if !self.is_state(this, STATE_TEXT_DECODER) {
    raise self.type_error("Illegal invocation")
  }
  if id == 31U {
    return self.str("utf-8")
  }
  if id == 32U {
    return self.hidden(this, 1U)
  }
  if id == 33U {
    return self.hidden(this, 2U)
  }
  // id == 34U: decode(input?, options?) with WHATWG streaming UTF-8 support
  let fatal = self.hidden(this, 1U) == val_true
  let ignore_bom = self.hidden(this, 2U) == val_true
  let mut stream = false
  let opts = self.arg(a, 1U)
  if !opts.is_undefined() {
    if !opts.is_object() {
      raise self.type_error("TextDecoder.decode options must be an object")
    }
    stream = self.truthy(self.get_str(opts, "stream"))
  }
  let inp = self.arg(a, 0U)
  let mut buf_idx = -1
  let mut off = 0
  let mut len = 0
  if !inp.is_undefined() {
    let cls = self.class_of(inp)
    if cls == CLASS_ARRAY_BUFFER {
      if !self.detached(inp) {
        let owner = self.shared_owner(inp)
        buf_idx = self.hidden(owner, 0U).as_int()
        off = 0
        len = if buf_idx >= 0 && buf_idx < self.buffers.length() {
          self.buffers[buf_idx].length()
        } else {
          0
        }
      }
    } else if cls == CLASS_TYPED_ARRAY || cls == CLASS_DATA_VIEW {
      match self.view_span(inp) {
        Some(span) => {
          buf_idx = u32i(span.index)
          off = span.off.to_int()
          len = span.bytes.to_int()
        }
        None => ()
      }
    } else {
      raise self.type_error(
        "The provided value is not of type '(ArrayBuffer or ArrayBufferView)'",
      )
    }
  }
  let packed = self.hidden(this, 4U).as_int()
  let pcnt = (packed >> 24) & 3
  let p0 = (packed >> 16) & 0xFF
  let p1 = (packed >> 8) & 0xFF
  let p2 = packed & 0xFF
  let total_len = pcnt + len
  if total_len == 0 {
    if !stream {
      self.set_hidden(this, 3U, val_false)
      self.set_hidden(this, 4U, Value::int(0))
    }
    return empty_string
  }
  let byte_at = fn(idx : Int) -> Int {
    if idx < pcnt {
      if idx == 0 { p0 } else if idx == 1 { p1 } else { p2 }
    } else {
      self.buffers[buf_idx][off + idx - pcnt].to_int() & 0xFF
    }
  }
  let bom_seen = self.hidden(this, 3U) == val_true
  let mut j = 0
  let mut next_bom_seen = bom_seen
  let mut next_packed = 0
  // Handle BOM across chunk boundaries (only before any byte has been emitted)
  if !ignore_bom && !bom_seen {
    if total_len < 3 && stream {
      if (total_len == 1 && byte_at(0) == 0xEF) ||
        (total_len == 2 && byte_at(0) == 0xEF && byte_at(1) == 0xBB) {
        let nb0 = byte_at(0)
        let nb1 = if total_len > 1 { byte_at(1) } else { 0 }
        self.set_hidden(
          this,
          4U,
          Value::int((total_len << 24) | (nb0 << 16) | (nb1 << 8)),
        )
        return empty_string
      }
    }
    if total_len >= 3 &&
      byte_at(0) == 0xEF &&
      byte_at(1) == 0xBB &&
      byte_at(2) == 0xBF {
      j = 3
      next_bom_seen = true
    } else {
      next_bom_seen = true
    }
  }
  let max_str = self.max_allowed_string_len().to_int()
  let sb = StringBuilder(capacity=if total_len < 65536 { total_len } else { 65536 })
  let mut units = 0
  while j < total_len {
    let b0 = byte_at(j)
    if b0 < 0x80 {
      units = units + 1
      if units > max_str {
        raise self.range_error("Invalid string length")
      }
      sb.write_char(b0.unsafe_to_char())
      j = j + 1
    } else if b0 >= 0xC2 && b0 <= 0xDF {
      if j + 1 >= total_len {
        if stream {
          next_packed = (1 << 24) | (b0 << 16)
          break
        }
        if fatal {
          self.set_hidden(this, 3U, val_false)
          self.set_hidden(this, 4U, Value::int(0))
          raise self.type_error("The encoded data was not valid for encoding utf-8")
        }
        units = units + 1
        if units > max_str {
          raise self.range_error("Invalid string length")
        }
        sb.write_char('\u{FFFD}')
        j = j + 1
      } else {
        let b1 = byte_at(j + 1)
        if (b1 & 0xC0) == 0x80 {
          units = units + 1
          if units > max_str {
            raise self.range_error("Invalid string length")
          }
          let cp = ((b0 & 0x1F) << 6) | (b1 & 0x3F)
          sb.write_char(cp.unsafe_to_char())
          j = j + 2
        } else {
          if fatal {
            self.set_hidden(this, 3U, val_false)
            self.set_hidden(this, 4U, Value::int(0))
            raise self.type_error("The encoded data was not valid for encoding utf-8")
          }
          units = units + 1
          if units > max_str {
            raise self.range_error("Invalid string length")
          }
          sb.write_char('\u{FFFD}')
          j = j + 1
        }
      }
    } else if b0 >= 0xE0 && b0 <= 0xEF {
      if j + 1 >= total_len {
        if stream {
          next_packed = (1 << 24) | (b0 << 16)
          break
        }
        if fatal {
          self.set_hidden(this, 3U, val_false)
          self.set_hidden(this, 4U, Value::int(0))
          raise self.type_error("The encoded data was not valid for encoding utf-8")
        }
        units = units + 1
        if units > max_str {
          raise self.range_error("Invalid string length")
        }
        sb.write_char('\u{FFFD}')
        j = j + 1
      } else {
        let b1 = byte_at(j + 1)
        let b1_ok = if b0 == 0xE0 {
          b1 >= 0xA0 && b1 <= 0xBF
        } else if b0 == 0xED {
          b1 >= 0x80 && b1 <= 0x9F
        } else {
          (b1 & 0xC0) == 0x80
        }
        if !b1_ok {
          if fatal {
            self.set_hidden(this, 3U, val_false)
            self.set_hidden(this, 4U, Value::int(0))
            raise self.type_error("The encoded data was not valid for encoding utf-8")
          }
          units = units + 1
          if units > max_str {
            raise self.range_error("Invalid string length")
          }
          sb.write_char('\u{FFFD}')
          j = j + 1
        } else if j + 2 >= total_len {
          if stream {
            next_packed = (2 << 24) | (b0 << 16) | (b1 << 8)
            break
          }
          if fatal {
            self.set_hidden(this, 3U, val_false)
            self.set_hidden(this, 4U, Value::int(0))
            raise self.type_error("The encoded data was not valid for encoding utf-8")
          }
          units = units + 1
          if units > max_str {
            raise self.range_error("Invalid string length")
          }
          sb.write_char('\u{FFFD}')
          j = j + 2
        } else {
          let b2 = byte_at(j + 2)
          if (b2 & 0xC0) == 0x80 {
            units = units + 1
            if units > max_str {
              raise self.range_error("Invalid string length")
            }
            let cp = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F)
            sb.write_char(cp.unsafe_to_char())
            j = j + 3
          } else {
            if fatal {
              self.set_hidden(this, 3U, val_false)
              self.set_hidden(this, 4U, Value::int(0))
              raise self.type_error("The encoded data was not valid for encoding utf-8")
            }
            units = units + 1
            if units > max_str {
              raise self.range_error("Invalid string length")
            }
            sb.write_char('\u{FFFD}')
            j = j + 2
          }
        }
      }
    } else if b0 >= 0xF0 && b0 <= 0xF4 {
      if j + 1 >= total_len {
        if stream {
          next_packed = (1 << 24) | (b0 << 16)
          break
        }
        if fatal {
          self.set_hidden(this, 3U, val_false)
          self.set_hidden(this, 4U, Value::int(0))
          raise self.type_error("The encoded data was not valid for encoding utf-8")
        }
        units = units + 1
        if units > max_str {
          raise self.range_error("Invalid string length")
        }
        sb.write_char('\u{FFFD}')
        j = j + 1
      } else {
        let b1 = byte_at(j + 1)
        let b1_ok = if b0 == 0xF0 {
          b1 >= 0x90 && b1 <= 0xBF
        } else if b0 == 0xF4 {
          b1 >= 0x80 && b1 <= 0x8F
        } else {
          (b1 & 0xC0) == 0x80
        }
        if !b1_ok {
          if fatal {
            self.set_hidden(this, 3U, val_false)
            self.set_hidden(this, 4U, Value::int(0))
            raise self.type_error("The encoded data was not valid for encoding utf-8")
          }
          units = units + 1
          if units > max_str {
            raise self.range_error("Invalid string length")
          }
          sb.write_char('\u{FFFD}')
          j = j + 1
        } else if j + 2 >= total_len {
          if stream {
            next_packed = (2 << 24) | (b0 << 16) | (b1 << 8)
            break
          }
          if fatal {
            self.set_hidden(this, 3U, val_false)
            self.set_hidden(this, 4U, Value::int(0))
            raise self.type_error("The encoded data was not valid for encoding utf-8")
          }
          units = units + 1
          if units > max_str {
            raise self.range_error("Invalid string length")
          }
          sb.write_char('\u{FFFD}')
          j = j + 2
        } else {
          let b2 = byte_at(j + 2)
          if (b2 & 0xC0) != 0x80 {
            if fatal {
              self.set_hidden(this, 3U, val_false)
              self.set_hidden(this, 4U, Value::int(0))
              raise self.type_error("The encoded data was not valid for encoding utf-8")
            }
            units = units + 1
            if units > max_str {
              raise self.range_error("Invalid string length")
            }
            sb.write_char('\u{FFFD}')
            j = j + 2
          } else if j + 3 >= total_len {
            if stream {
              next_packed = (3 << 24) | (b0 << 16) | (b1 << 8) | b2
              break
            }
            if fatal {
              self.set_hidden(this, 3U, val_false)
              self.set_hidden(this, 4U, Value::int(0))
              raise self.type_error("The encoded data was not valid for encoding utf-8")
            }
            units = units + 1
            if units > max_str {
              raise self.range_error("Invalid string length")
            }
            sb.write_char('\u{FFFD}')
            j = j + 3
          } else {
            let b3 = byte_at(j + 3)
            if (b3 & 0xC0) == 0x80 {
              units = units + 2
              if units > max_str {
                raise self.range_error("Invalid string length")
              }
              let cp = ((b0 & 0x07) << 18) |
                ((b1 & 0x3F) << 12) |
                ((b2 & 0x3F) << 6) |
                (b3 & 0x3F)
              sb.write_char(cp.unsafe_to_char())
              j = j + 4
            } else {
              if fatal {
                self.set_hidden(this, 3U, val_false)
                self.set_hidden(this, 4U, Value::int(0))
                raise self.type_error("The encoded data was not valid for encoding utf-8")
              }
              units = units + 1
              if units > max_str {
                raise self.range_error("Invalid string length")
              }
              sb.write_char('\u{FFFD}')
              j = j + 3
            }
          }
        }
      }
    } else {
      if fatal {
        self.set_hidden(this, 3U, val_false)
        self.set_hidden(this, 4U, Value::int(0))
        raise self.type_error("The encoded data was not valid for encoding utf-8")
      }
      units = units + 1
      if units > max_str {
        raise self.range_error("Invalid string length")
      }
      sb.write_char('\u{FFFD}')
      j = j + 1
    }
    if (j & 1023) == 0 {
      self.poll_work(128UL)
    }
  }
  if stream {
    self.set_hidden(this, 3U, Value::bool(next_bom_seen))
    self.set_hidden(this, 4U, Value::int(next_packed))
  } else {
    self.set_hidden(this, 3U, val_false)
    self.set_hidden(this, 4U, Value::int(0))
  }
  self.str(sb.to_string())
}

// ============================================================================
// URL & URLSearchParams (WHATWG)
// ============================================================================

///|
priv struct WebParsedUrl {
  scheme : String
  username : String
  password : String
  hostname : String
  port : String
  pathname : String
  search : String
  hash : String
  opaque_path : Bool
}

///|
fn web_ascii_lower(s : String) -> String {
  let sb = StringBuilder(capacity=s.length())
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int()
    if cu >= 65 && cu <= 90 {
      sb.write_char((cu + 32).unsafe_to_char())
    } else {
      sb.write_char(cu.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
fn web_is_special_scheme(scheme : String) -> Bool {
  scheme == "http:" ||
  scheme == "https:" ||
  scheme == "ws:" ||
  scheme == "wss:" ||
  scheme == "ftp:" ||
  scheme == "file:"
}

///|
fn web_default_port(scheme : String) -> String {
  match scheme {
    "http:" | "ws:" => "80"
    "https:" | "wss:" => "443"
    "ftp:" => "21"
    _ => ""
  }
}

///|
fn web_hex_upper(n : Int) -> Char {
  if n < 10 {
    (48 + n).unsafe_to_char()
  } else {
    (55 + n).unsafe_to_char()
  }
}

///|
fn web_hex_val(c : Int) -> Int {
  if c >= 48 && c <= 57 {
    c - 48
  } else if c >= 65 && c <= 70 {
    c - 55
  } else if c >= 97 && c <= 102 {
    c - 87
  } else {
    -1
  }
}

///|
fn web_clean_url_input(raw : String) -> String {
  let len = raw.length()
  let mut start = 0
  while start < len && raw.code_unit_at(start).to_int() <= 0x20 {
    start = start + 1
  }
  let mut end = len
  while end > start && raw.code_unit_at(end - 1).to_int() <= 0x20 {
    end = end - 1
  }
  let sb = StringBuilder(capacity=end - start)
  for i = start; i < end; i = i + 1 {
    let c = raw.code_unit_at(i).to_int()
    if c != 9 && c != 10 && c != 13 {
      sb.write_char(c.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
fn web_is_scheme_start(c : Int) -> Bool {
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
}

///|
fn web_is_scheme_char(c : Int) -> Bool {
  web_is_scheme_start(c) || (c >= 48 && c <= 57) || c == 43 || c == 45 || c == 46
}

///|
fn web_find_scheme_end(s : String) -> Int {
  let len = s.length()
  if len < 2 || !web_is_scheme_start(s.code_unit_at(0).to_int()) {
    return -1
  }
  for i = 1; i < len; i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c == 58 {
      return i
    }
    if !web_is_scheme_char(c) {
      return -1
    }
  }
  -1
}

///|
fn web_find_char(s : String, target : Int, start : Int, end : Int) -> Int {
  for i = start; i < end; i = i + 1 {
    if s.code_unit_at(i).to_int() == target {
      return i
    }
  }
  -1
}

///|
fn web_string_to_utf8(s : String) -> Array[Byte] {
  let out : Array[Byte] = Array(capacity=s.length())
  let len = s.length()
  let mut i = 0
  while i < len {
    let cu = s.code_unit_at(i).to_int()
    if cu >= 0xD800 && cu <= 0xDBFF && i + 1 < len {
      let lo = s.code_unit_at(i + 1).to_int()
      if lo >= 0xDC00 && lo <= 0xDFFF {
        let cp = (0x10000 + ((cu - 0xD800) << 10) + (lo - 0xDC00)).reinterpret_as_uint()
        push_utf8_cp(out, cp)
        i = i + 2
        continue
      }
    }
    if cu >= 0xD800 && cu <= 0xDFFF {
      push_utf8_cp(out, 0xFFFDU)
    } else {
      push_utf8_cp(out, cu.reinterpret_as_uint())
    }
    i = i + 1
  }
  out
}

///|
fn web_percent_encode_component(s : String, mode : Int) -> String {
  // mode: 0 = path, 1 = query, 2 = fragment, 3 = userinfo
  let bytes = web_string_to_utf8(s)
  let sb = StringBuilder(capacity=bytes.length())
  for b in bytes {
    let u = b.to_int() & 0xFF
    let enc = if u <= 0x1F || u >= 0x7F {
      true
    } else if mode == 2 {
      u == 0x20 || u == 0x22 || u == 0x3C || u == 0x3E || u == 0x60
    } else if mode == 1 {
      u == 0x20 || u == 0x22 || u == 0x23 || u == 0x3C || u == 0x3E
    } else if mode == 0 {
      u == 0x20 ||
      u == 0x22 ||
      u == 0x23 ||
      u == 0x3C ||
      u == 0x3E ||
      u == 0x3F ||
      u == 0x60 ||
      u == 0x7B ||
      u == 0x7D
    } else {
      u == 0x20 ||
      u == 0x22 ||
      u == 0x23 ||
      u == 0x2F ||
      u == 0x3A ||
      u == 0x3B ||
      u == 0x3C ||
      u == 0x3D ||
      u == 0x3E ||
      u == 0x3F ||
      u == 0x40 ||
      u == 0x5B ||
      u == 0x5C ||
      u == 0x5D ||
      u == 0x5E ||
      u == 0x60 ||
      u == 0x7B ||
      u == 0x7C ||
      u == 0x7D
    }
    if enc {
      sb.write_char('%')
      sb.write_char(web_hex_upper((u >> 4) & 0xF))
      sb.write_char(web_hex_upper(u & 0xF))
    } else {
      sb.write_char(u.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
fn web_parse_port(raw : String, scheme : String) -> String? {
  if raw.is_empty() {
    return Some("")
  }
  let mut acc = 0
  for i = 0; i < raw.length(); i = i + 1 {
    let c = raw.code_unit_at(i).to_int()
    if c < 48 || c > 57 {
      return None
    }
    acc = acc * 10 + (c - 48)
    if acc > 65535 {
      return None
    }
  }
  let norm = acc.to_string()
  if norm == web_default_port(scheme) {
    Some("")
  } else {
    Some(norm)
  }
}

///|
fn web_normalize_pathname(raw : String, backslash_to_slash : Bool) -> String {
  if raw.is_empty() {
    return "/"
  }
  let segs : Array[String] = []
  let len = raw.length()
  let mut i = 0
  let mut trailing_slash = false
  while i < len {
    while i < len {
      let c = raw.code_unit_at(i).to_int()
      if c == 47 || (backslash_to_slash && c == 92) {
        i = i + 1
      } else {
        break
      }
    }
    if i == len {
      trailing_slash = true
      break
    }
    let start = i
    while i < len {
      let c = raw.code_unit_at(i).to_int()
      if c == 47 || (backslash_to_slash && c == 92) {
        break
      }
      i = i + 1
    }
    if i > start {
      let seg = raw[start:i].to_owned()
      let low = web_ascii_lower(seg)
      if seg == "." || low == "%2e" {
        if i == len {
          trailing_slash = true
        }
      } else if seg == ".." || low == ".%2e" || low == "%2e." || low == "%2e%2e" {
        if !segs.is_empty() {
          ignore(segs.pop())
        }
        if i == len {
          trailing_slash = true
        }
      } else {
        segs.push(web_percent_encode_component(seg, 0))
        trailing_slash = false
      }
    }
  }
  if segs.is_empty() {
    return "/"
  }
  let sb = StringBuilder()
  for seg in segs {
    sb.write_char('/')
    sb.write_string(seg)
  }
  if trailing_slash {
    sb.write_char('/')
  }
  sb.to_string()
}

///|
fn web_parse_hostport(
  hostport : String,
  scheme : String,
  special : Bool,
) -> (String, String)? {
  let mut hostname = ""
  let mut raw_port = ""
  if hostport.has_prefix("[") {
    let close = web_find_char(hostport, 93, 1, hostport.length())
    if close < 0 {
      return None
    }
    hostname = web_ascii_lower(hostport[0:close + 1].to_owned())
    if close + 1 < hostport.length() {
      if hostport.code_unit_at(close + 1).to_int() != 58 {
        return None
      }
      raw_port = hostport[close + 2:hostport.length()].to_owned()
    }
  } else {
    let p_colon = web_find_char(hostport, 58, 0, hostport.length())
    if p_colon >= 0 {
      hostname = web_ascii_lower(hostport[0:p_colon].to_owned())
      raw_port = hostport[p_colon + 1:hostport.length()].to_owned()
    } else {
      hostname = web_ascii_lower(hostport)
    }
    // Reject forbidden host code points for special schemes
    if special {
      for i = 0; i < hostname.length(); i = i + 1 {
        let c = hostname.code_unit_at(i).to_int()
        if c <= 0x20 ||
          c == 0x23 ||
          c == 0x2F ||
          c == 0x3A ||
          c == 0x3C ||
          c == 0x3E ||
          c == 0x3F ||
          c == 0x40 ||
          c == 0x5B ||
          c == 0x5C ||
          c == 0x5D ||
          c == 0x5E ||
          c == 0x7C {
          return None
        }
      }
    }
  }
  if special && scheme != "file:" && hostname.is_empty() {
    return None
  }
  match web_parse_port(raw_port, scheme) {
    Some(port) => Some((hostname, port))
    None => None
  }
}

///|
fn web_parse_absolute_url(raw : String) -> WebParsedUrl? {
  let s = web_clean_url_input(raw)
  let colon = web_find_scheme_end(s)
  if colon < 0 {
    return None
  }
  let scheme = web_ascii_lower(s[0:colon + 1].to_owned())
  let special = web_is_special_scheme(scheme)
  let len = s.length()
  let mut end = len
  let mut hash = ""
  let hp = web_find_char(s, 35, colon + 1, end)
  if hp >= 0 {
    hash = if hp + 1 < end {
      "#" + web_percent_encode_component(s[hp + 1:end].to_owned(), 2)
    } else {
      ""
    }
    end = hp
  }
  let mut search = ""
  let qp = web_find_char(s, 63, colon + 1, end)
  if qp >= 0 {
    search = if qp + 1 < end {
      "?" + web_percent_encode_component(s[qp + 1:end].to_owned(), 1)
    } else {
      ""
    }
    end = qp
  }
  let after = colon + 1
  let has_slashes = after + 1 < end &&
    (
      s.code_unit_at(after).to_int() == 47 ||
      (special && s.code_unit_at(after).to_int() == 92)
    ) &&
    (
      s.code_unit_at(after + 1).to_int() == 47 ||
      (special && s.code_unit_at(after + 1).to_int() == 92)
    )
  if !has_slashes {
    if special && scheme != "file:" {
      return None
    }
    let path = web_percent_encode_component(s[after:end].to_owned(), 0)
    return Some({
      scheme,
      username: "",
      password: "",
      hostname: "",
      port: "",
      pathname: path,
      search,
      hash,
      opaque_path: !special,
    })
  }
  let mut auth_start = after + 2
  if special {
    while auth_start < end &&
      (
        s.code_unit_at(auth_start).to_int() == 47 ||
        s.code_unit_at(auth_start).to_int() == 92
      ) {
      auth_start = auth_start + 1
    }
  }
  let mut path_start = end
  for i = auth_start; i < end; i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c == 47 || (special && c == 92) {
      path_start = i
      break
    }
  }
  let authority = s[auth_start:path_start].to_owned()
  let raw_path = if path_start < end { s[path_start:end].to_owned() } else { "/" }
  let mut username = ""
  let mut password = ""
  let mut hostport = authority
  let mut at_pos = -1
  for i = 0; i < authority.length(); i = i + 1 {
    if authority.code_unit_at(i).to_int() == 64 {
      at_pos = i
    }
  }
  if at_pos >= 0 {
    let userinfo = authority[0:at_pos].to_owned()
    hostport = authority[at_pos + 1:authority.length()].to_owned()
    let u_colon = web_find_char(userinfo, 58, 0, userinfo.length())
    if u_colon >= 0 {
      username = web_percent_encode_component(userinfo[0:u_colon].to_owned(), 3)
      password = web_percent_encode_component(
        userinfo[u_colon + 1:userinfo.length()].to_owned(),
        3,
      )
    } else {
      username = web_percent_encode_component(userinfo, 3)
    }
  }
  let (hostname, port) = match web_parse_hostport(hostport, scheme, special) {
    Some(pair) => pair
    None => return None
  }
  Some({
    scheme,
    username,
    password,
    hostname,
    port,
    pathname: web_normalize_pathname(raw_path, special),
    search,
    hash,
    opaque_path: false,
  })
}

///|
fn web_parse_url_with_base(
  raw_input : String,
  raw_base : String?,
) -> WebParsedUrl? {
  let r = web_clean_url_input(raw_input)
  if web_find_scheme_end(r) >= 0 {
    return web_parse_absolute_url(r)
  }
  let base_str = match raw_base {
    Some(bs) => bs
    None => return None
  }
  let base = match web_parse_absolute_url(base_str) {
    Some(b) => b
    None => return None
  }
  if r.is_empty() {
    return Some({ ..base, hash: "" })
  }
  if r.has_prefix("//") || (web_is_special_scheme(base.scheme) && r.has_prefix("\\\\")) {
    return web_parse_absolute_url(base.scheme + r)
  }
  if r.has_prefix("#") {
    let h = if r.length() > 1 {
      "#" + web_percent_encode_component(r[1:r.length()].to_owned(), 2)
    } else {
      ""
    }
    return Some({ ..base, hash: h })
  }
  if r.has_prefix("?") {
    let hp = web_find_char(r, 35, 1, r.length())
    if hp >= 0 {
      let qs = if hp > 1 {
        "?" + web_percent_encode_component(r[1:hp].to_owned(), 1)
      } else {
        ""
      }
      let h = if hp + 1 < r.length() {
        "#" + web_percent_encode_component(r[hp + 1:r.length()].to_owned(), 2)
      } else {
        ""
      }
      return Some({ ..base, search: qs, hash: h })
    }
    let qs = if r.length() > 1 {
      "?" + web_percent_encode_component(r[1:r.length()].to_owned(), 1)
    } else {
      ""
    }
    return Some({ ..base, search: qs, hash: "" })
  }
  if base.opaque_path {
    return None
  }
  let special = web_is_special_scheme(base.scheme)
  let mut ref_end = r.length()
  let mut ref_hash = ""
  let hp = web_find_char(r, 35, 0, ref_end)
  if hp >= 0 {
    ref_hash = if hp + 1 < ref_end {
      "#" + web_percent_encode_component(r[hp + 1:ref_end].to_owned(), 2)
    } else {
      ""
    }
    ref_end = hp
  }
  let mut ref_search = ""
  let qp = web_find_char(r, 63, 0, ref_end)
  if qp >= 0 {
    ref_search = if qp + 1 < ref_end {
      "?" + web_percent_encode_component(r[qp + 1:ref_end].to_owned(), 1)
    } else {
      ""
    }
    ref_end = qp
  }
  let ref_path = r[0:ref_end].to_owned()
  let next_path = if ref_path.has_prefix("/") || (special && ref_path.has_prefix("\\")) {
    web_normalize_pathname(ref_path, special)
  } else {
    let mut last_slash = -1
    for i = 0; i < base.pathname.length(); i = i + 1 {
      if base.pathname.code_unit_at(i).to_int() == 47 {
        last_slash = i
      }
    }
    let dir = if last_slash >= 0 {
      base.pathname[0:last_slash + 1].to_owned()
    } else {
      "/"
    }
    web_normalize_pathname(dir + ref_path, special)
  }
  Some({ ..base, pathname: next_path, search: ref_search, hash: ref_hash })
}

///|
fn web_url_host(hostname : String, port : String) -> String {
  if port.is_empty() {
    hostname
  } else {
    "\{hostname}:\{port}"
  }
}

///|
fn web_url_origin(scheme : String, hostname : String, port : String, opaque_path : Bool) -> String {
  if opaque_path ||
    hostname.is_empty() ||
    (scheme != "http:" &&
      scheme != "https:" &&
      scheme != "ws:" &&
      scheme != "wss:" &&
      scheme != "ftp:") {
    return "null"
  }
  "\{scheme}//\{web_url_host(hostname, port)}"
}

///|
fn web_url_href(
  scheme : String,
  username : String,
  password : String,
  hostname : String,
  port : String,
  pathname : String,
  search : String,
  hash : String,
  opaque_path : Bool,
) -> String {
  let sb = StringBuilder()
  sb.write_string(scheme)
  if !opaque_path {
    sb.write_string("//")
    if !username.is_empty() || !password.is_empty() {
      sb.write_string(username)
      if !password.is_empty() {
        sb.write_char(':')
        sb.write_string(password)
      }
      sb.write_char('@')
    }
    sb.write_string(web_url_host(hostname, port))
  }
  sb.write_string(pathname)
  sb.write_string(search)
  sb.write_string(hash)
  sb.to_string()
}

///|
fn web_encode_form_component(s : String) -> String {
  let bytes = web_string_to_utf8(s)
  let sb = StringBuilder(capacity=bytes.length())
  for b in bytes {
    let u = b.to_int() & 0xFF
    if u == 0x20 {
      sb.write_char('+')
    } else if (u >= 0x30 && u <= 0x39) ||
      (u >= 0x41 && u <= 0x5A) ||
      (u >= 0x61 && u <= 0x7A) ||
      u == 0x2A ||
      u == 0x2D ||
      u == 0x2E ||
      u == 0x5F {
      sb.write_char(u.unsafe_to_char())
    } else {
      sb.write_char('%')
      sb.write_char(web_hex_upper((u >> 4) & 0xF))
      sb.write_char(web_hex_upper(u & 0xF))
    }
  }
  sb.to_string()
}

///|
fn web_decode_utf8_bytes(bytes : Array[Byte]) -> String {
  let sb = StringBuilder(capacity=bytes.length())
  let len = bytes.length()
  let mut j = 0
  while j < len {
    let b0 = bytes[j].to_int() & 0xFF
    if b0 < 0x80 {
      sb.write_char(b0.unsafe_to_char())
      j = j + 1
    } else if b0 >= 0xC2 && b0 <= 0xDF && j + 1 < len {
      let b1 = bytes[j + 1].to_int() & 0xFF
      if (b1 & 0xC0) == 0x80 {
        sb.write_char((((b0 & 0x1F) << 6) | (b1 & 0x3F)).unsafe_to_char())
        j = j + 2
      } else {
        sb.write_char('\u{FFFD}')
        j = j + 1
      }
    } else if b0 >= 0xE0 && b0 <= 0xEF && j + 2 < len {
      let b1 = bytes[j + 1].to_int() & 0xFF
      let b2 = bytes[j + 2].to_int() & 0xFF
      let valid_b1 = if b0 == 0xE0 {
        b1 >= 0xA0 && b1 <= 0xBF
      } else if b0 == 0xED {
        b1 >= 0x80 && b1 <= 0x9F
      } else {
        (b1 & 0xC0) == 0x80
      }
      if valid_b1 && (b2 & 0xC0) == 0x80 {
        sb.write_char(
          (((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F)).unsafe_to_char(),
        )
        j = j + 3
      } else {
        sb.write_char('\u{FFFD}')
        j = j + 1
      }
    } else if b0 >= 0xF0 && b0 <= 0xF4 && j + 3 < len {
      let b1 = bytes[j + 1].to_int() & 0xFF
      let b2 = bytes[j + 2].to_int() & 0xFF
      let b3 = bytes[j + 3].to_int() & 0xFF
      let valid_b1 = if b0 == 0xF0 {
        b1 >= 0x90 && b1 <= 0xBF
      } else if b0 == 0xF4 {
        b1 >= 0x80 && b1 <= 0x8F
      } else {
        (b1 & 0xC0) == 0x80
      }
      if valid_b1 && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80 {
        sb.write_char(
          (
            ((b0 & 0x07) << 18) |
            ((b1 & 0x3F) << 12) |
            ((b2 & 0x3F) << 6) |
            (b3 & 0x3F)
          ).unsafe_to_char(),
        )
        j = j + 4
      } else {
        sb.write_char('\u{FFFD}')
        j = j + 1
      }
    } else {
      sb.write_char('\u{FFFD}')
      j = j + 1
    }
  }
  sb.to_string()
}

///|
fn web_decode_form_component(s : String) -> String {
  let bytes : Array[Byte] = Array(capacity=s.length())
  let len = s.length()
  let mut i = 0
  while i < len {
    let cu = s.code_unit_at(i).to_int()
    if cu == 43 {
      bytes.push(b' ')
      i = i + 1
    } else if cu == 37 && i + 2 < len {
      let hi = web_hex_val(s.code_unit_at(i + 1).to_int())
      let lo = web_hex_val(s.code_unit_at(i + 2).to_int())
      if hi >= 0 && lo >= 0 {
        bytes.push(((hi << 4) | lo).to_byte())
        i = i + 3
        continue
      }
      bytes.push(b'%')
      i = i + 1
    } else if cu >= 0xD800 && cu <= 0xDBFF && i + 1 < len {
      let lo = s.code_unit_at(i + 1).to_int()
      if lo >= 0xDC00 && lo <= 0xDFFF {
        let cp = (0x10000 + ((cu - 0xD800) << 10) + (lo - 0xDC00)).reinterpret_as_uint()
        push_utf8_cp(bytes, cp)
        i = i + 2
      } else {
        push_utf8_cp(bytes, 0xFFFDU)
        i = i + 1
      }
    } else if cu >= 0xD800 && cu <= 0xDFFF {
      push_utf8_cp(bytes, 0xFFFDU)
      i = i + 1
    } else {
      push_utf8_cp(bytes, cu.reinterpret_as_uint())
      i = i + 1
    }
  }
  web_decode_utf8_bytes(bytes)
}

///|
fn Runtime::web_sp_populate_from_query(
  self : Runtime,
  entries_arr : Value,
  raw_query : String,
) -> Unit raise Throw {
  // Clear existing entries
  self.set_array_len(entries_arr.ix(), 0U)
  self.set_elems(entries_arr.ix(), 0U)
  let q = if raw_query.has_prefix("?") {
    raw_query[1:raw_query.length()].to_owned()
  } else {
    raw_query
  }
  if q.is_empty() {
    return
  }
  self.with_root(entries_arr, (aroot) => {
    let mut start = 0
    let len = q.length()
    let mut pairs = 0
    for i = 0; i <= len; i = i + 1 {
      if i == len || q.code_unit_at(i).to_int() == 38 {
        if i > start {
          let seg = q[start:i].to_owned()
          let eq = web_find_char(seg, 61, 0, seg.length())
          let (k, v) = if eq >= 0 {
            (
              web_decode_form_component(seg[0:eq].to_owned()),
              web_decode_form_component(seg[eq + 1:seg.length()].to_owned()),
            )
          } else {
            (web_decode_form_component(seg), "")
          }
          let kv = self.str(k)
          self.with_root(kv, (kroot) => {
            let vv = self.str(v)
            self.with_root(vv, (vroot) => {
              self.array_push_checked(self.rooted(aroot), self.rooted(kroot))
              self.array_push_checked(self.rooted(aroot), self.rooted(vroot))
            })
          })
          pairs = pairs + 1
          if (pairs & 63) == 0 {
            self.poll_work(64UL)
          }
        }
        start = i + 1
      }
    }
  })
}

///|
fn Runtime::web_sp_serialize(
  self : Runtime,
  entries_arr : Value,
) -> String raise Throw {
  let n = u32i(self.array_len(entries_arr.ix()))
  let sb = StringBuilder()
  let max_str = self.max_allowed_string_len().to_int()
  let mut i = 0
  let mut out_len = 0
  while i + 1 < n {
    if i > 0 {
      sb.write_char('&')
      out_len = out_len + 1
    }
    let k = self.to_mbt_string(self.get(entries_arr, Key::index(i2u32(i))))
    let v = self.to_mbt_string(self.get(entries_arr, Key::index(i2u32(i + 1))))
    let ek = web_encode_form_component(k)
    let ev = web_encode_form_component(v)
    out_len = out_len + ek.length() + 1 + ev.length()
    if out_len > max_str {
      raise self.range_error("Invalid string length")
    }
    sb.write_string(ek)
    sb.write_char('=')
    sb.write_string(ev)
    i = i + 2
    if (i & 127) == 0 {
      self.poll_work(64UL)
    }
  }
  sb.to_string()
}

///|
fn Runtime::web_sp_sync_owner(self : Runtime, sp : Value) -> Unit raise Throw {
  let owner = self.hidden(sp, 2U)
  if self.is_state(owner, STATE_URL) {
    self.with_root(owner, (oroot) => {
      let serialized = self.web_sp_serialize(self.hidden(sp, 1U))
      let search_str = if serialized.is_empty() { "" } else { "?" + serialized }
      let sv = self.web_checked_str(search_str)
      self.set_hidden(self.rooted(oroot), 7U, sv)
    })
  }
}

///|
fn Runtime::web_replace_array(
  self : Runtime,
  arr : Value,
  items : Array[Value],
) -> Unit {
  self.no_gc = self.no_gc + 1U
  self.set_array_len(arr.ix(), 0U)
  self.set_elems(arr.ix(), 0U)
  for j = 0; j < items.length(); j = j + 1 {
    self.array_push(arr, items[j])
  }
  self.no_gc = self.no_gc - 1U
}

///|
fn Runtime::web_make_url_object(
  self : Runtime,
  proto : Value,
  parsed : WebParsedUrl,
) -> Value raise Throw {
  let u = self.new_state_object(proto, STATE_URL, [
    empty_string,
    empty_string,
    empty_string,
    empty_string,
    empty_string,
    empty_string,
    empty_string,
    empty_string,
    val_false,
    val_undefined,
  ])
  self.web_url_apply_parsed(u, parsed)
  u
}

///|
fn Runtime::web_checked_str(self : Runtime, s : String) -> Value raise Throw {
  let n = s.length().to_uint64()
  if n >= 64UL {
    self.poll_work(1UL + n / 8UL)
  }
  self.check_string_len(n, true)
  self.str(s)
}

///|
fn Runtime::web_url_apply_parsed(
  self : Runtime,
  u : Value,
  parsed : WebParsedUrl,
) -> Unit raise Throw {
  self.check_string_len(parsed.scheme.length().to_uint64(), true)
  self.check_string_len(parsed.username.length().to_uint64(), true)
  self.check_string_len(parsed.password.length().to_uint64(), true)
  self.check_string_len(parsed.hostname.length().to_uint64(), true)
  self.check_string_len(parsed.port.length().to_uint64(), true)
  self.check_string_len(parsed.pathname.length().to_uint64(), true)
  self.check_string_len(parsed.search.length().to_uint64(), true)
  self.check_string_len(parsed.hash.length().to_uint64(), true)
  self.with_root(u, (uroot) => {
    let s1 = self.web_checked_str(parsed.scheme)
    self.set_hidden(self.rooted(uroot), 1U, s1)
    let s2 = self.web_checked_str(parsed.username)
    self.set_hidden(self.rooted(uroot), 2U, s2)
    let s3 = self.web_checked_str(parsed.password)
    self.set_hidden(self.rooted(uroot), 3U, s3)
    let s4 = self.web_checked_str(parsed.hostname)
    self.set_hidden(self.rooted(uroot), 4U, s4)
    let s5 = self.web_checked_str(parsed.port)
    self.set_hidden(self.rooted(uroot), 5U, s5)
    let s6 = self.web_checked_str(parsed.pathname)
    self.set_hidden(self.rooted(uroot), 6U, s6)
    let s7 = self.web_checked_str(parsed.search)
    self.set_hidden(self.rooted(uroot), 7U, s7)
    let s8 = self.web_checked_str(parsed.hash)
    self.set_hidden(self.rooted(uroot), 8U, s8)
    self.set_hidden(self.rooted(uroot), 9U, Value::bool(parsed.opaque_path))
    let sp = self.hidden(self.rooted(uroot), 10U)
    if self.is_state(sp, STATE_URL_SEARCH_PARAMS) {
      self.web_sp_populate_from_query(self.hidden(sp, 1U), parsed.search)
    }
  })
}

///|
fn Runtime::web_url_href_of(self : Runtime, u : Value) -> String {
  web_url_href(
    self.to_mbt_string(self.hidden(u, 1U)),
    self.to_mbt_string(self.hidden(u, 2U)),
    self.to_mbt_string(self.hidden(u, 3U)),
    self.to_mbt_string(self.hidden(u, 4U)),
    self.to_mbt_string(self.hidden(u, 5U)),
    self.to_mbt_string(self.hidden(u, 6U)),
    self.to_mbt_string(self.hidden(u, 7U)),
    self.to_mbt_string(self.hidden(u, 8U)),
    self.hidden(u, 9U) == val_true,
  )
}

///|
fn Runtime::web_url_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  if id == 40U || id == 41U || id == 42U {
    if id == 40U && self.new_target.is_undefined() {
      raise self.type_error("Class constructor URL cannot be invoked without 'new'")
    }
    if a.argc == 0U {
      raise self.type_error("URL requires at least 1 argument")
    }
    let raw_in = self.to_text(self.arg(a, 0U))
    self.poll_work(1UL + raw_in.length().to_uint64() / 8UL)
    let raw_base : String? = if a.argc >= 2U && !self.arg(a, 1U).is_undefined() {
      let b = self.to_text(self.arg(a, 1U))
      self.poll_work(1UL + b.length().to_uint64() / 8UL)
      Some(b)
    } else {
      None
    }
    let parsed = web_parse_url_with_base(raw_in, raw_base)
    if id == 41U {
      return Value::bool(parsed is Some(_))
    }
    match parsed {
      Some(p) => {
        let proto = if id == 40U {
          self.proto_from_new_target(P_URL)
        } else {
          self.proto(P_URL)
        }
        return self.web_make_url_object(proto, p)
      }
      None =>
        if id == 42U {
          return val_null
        } else {
          raise self.type_error("Invalid URL: \{raw_in}")
        }
    }
  }
  let this = self.this_val(a)
  if !self.is_state(this, STATE_URL) {
    raise self.type_error("Illegal invocation")
  }
  match id {
    43U | 65U => self.web_checked_str(self.web_url_href_of(this))
    44U =>
      self.web_checked_str(
        web_url_origin(
          self.to_mbt_string(self.hidden(this, 1U)),
          self.to_mbt_string(self.hidden(this, 4U)),
          self.to_mbt_string(self.hidden(this, 5U)),
          self.hidden(this, 9U) == val_true,
        ),
      )
    45U => self.hidden(this, 1U)
    46U => self.hidden(this, 2U)
    47U => self.hidden(this, 3U)
    48U =>
      self.web_checked_str(
        web_url_host(
          self.to_mbt_string(self.hidden(this, 4U)),
          self.to_mbt_string(self.hidden(this, 5U)),
        ),
      )
    49U => self.hidden(this, 4U)
    50U => self.hidden(this, 5U)
    51U => self.hidden(this, 6U)
    52U => self.hidden(this, 7U)
    53U => {
      let existing = self.hidden(this, 10U)
      if self.is_state(existing, STATE_URL_SEARCH_PARAMS) {
        return existing
      }
      self.with_root(this, (uroot) => {
        let arr = self.new_array([])
        self.with_root(arr, (aroot) => {
          let search_s = self.to_mbt_string(
            self.hidden(self.rooted(uroot), 7U),
          )
          self.web_sp_populate_from_query(self.rooted(aroot), search_s)
          let sp = self.new_state_object(
            self.proto(P_URL_SEARCH_PARAMS),
            STATE_URL_SEARCH_PARAMS,
            [self.rooted(aroot), self.rooted(uroot)],
          )
          self.set_hidden(self.rooted(uroot), 10U, sp)
          sp
        })
      })
    }
    54U => self.hidden(this, 8U)
    55U => {
      // set href
      let next_s = self.to_text(self.arg(a, 0U))
      self.poll_work(1UL + next_s.length().to_uint64() / 8UL)
      match web_parse_absolute_url(next_s) {
        Some(p) => {
          self.web_url_apply_parsed(this, p)
          val_undefined
        }
        None => raise self.type_error("Invalid URL: \{next_s}")
      }
    }
    56U => {
      // set protocol
      let raw_in = self.to_text(self.arg(a, 0U))
      self.poll_work(1UL + raw_in.length().to_uint64() / 8UL)
      let raw = web_clean_url_input(raw_in)
      let cand = if raw.has_suffix(":") { raw } else { raw + ":" }
      let colon = web_find_scheme_end(cand)
      if colon == cand.length() - 1 {
        let new_scheme = web_ascii_lower(cand)
        let cur_scheme = self.to_mbt_string(self.hidden(this, 1U))
        if web_is_special_scheme(new_scheme) == web_is_special_scheme(cur_scheme) {
          self.with_root(this, (uroot) => {
            let sv = self.web_checked_str(new_scheme)
            self.set_hidden(self.rooted(uroot), 1U, sv)
            let cur_port = self.to_mbt_string(
              self.hidden(self.rooted(uroot), 5U),
            )
            if !cur_port.is_empty() && cur_port == web_default_port(new_scheme) {
              self.set_hidden(self.rooted(uroot), 5U, empty_string)
            }
          })
        }
      }
      val_undefined
    }
    57U => {
      // set username
      if self.hidden(this, 9U) != val_true {
        let raw_in = self.to_text(self.arg(a, 0U))
        self.poll_work(1UL + raw_in.length().to_uint64() / 8UL)
        let v = web_percent_encode_component(raw_in, 3)
        self.with_root(this, (uroot) => {
          let sv = self.web_checked_str(v)
          self.set_hidden(self.rooted(uroot), 2U, sv)
        })
      }
      val_undefined
    }
    58U => {
      // set password
      if self.hidden(this, 9U) != val_true {
        let raw_in = self.to_text(self.arg(a, 0U))
        self.poll_work(1UL + raw_in.length().to_uint64() / 8UL)
        let v = web_percent_encode_component(raw_in, 3)
        self.with_root(this, (uroot) => {
          let sv = self.web_checked_str(v)
          self.set_hidden(self.rooted(uroot), 3U, sv)
        })
      }
      val_undefined
    }
    59U => {
      // set host
      if self.hidden(this, 9U) != val_true {
        let scheme = self.to_mbt_string(self.hidden(this, 1U))
        let raw_in = self.to_text(self.arg(a, 0U))
        self.poll_work(1UL + raw_in.length().to_uint64() / 8UL)
        let v = web_clean_url_input(raw_in)
        match web_parse_hostport(v, scheme, web_is_special_scheme(scheme)) {
          Some((hn, pt)) =>
            self.with_root(this, (uroot) => {
              let hnv = self.web_checked_str(hn)
              self.set_hidden(self.rooted(uroot), 4U, hnv)
              let ptv = self.web_checked_str(pt)
              self.set_hidden(self.rooted(uroot), 5U, ptv)
            })
          None => ()
        }
      }
      val_undefined
    }
    60U => {
      // set hostname
      if self.hidden(this, 9U) != val_true {
        let scheme = self.to_mbt_string(self.hidden(this, 1U))
        let raw_in = self.to_text(self.arg(a, 0U))
        self.poll_work(1UL + raw_in.length().to_uint64() / 8UL)
        let v = web_clean_url_input(raw_in)
        let special = web_is_special_scheme(scheme)
        if !v.contains(":") || v.has_prefix("[") {
          match web_parse_hostport(v, scheme, special) {
            Some((hn, _)) =>
              self.with_root(this, (uroot) => {
                let hnv = self.web_checked_str(hn)
                self.set_hidden(self.rooted(uroot), 4U, hnv)
              })
            None => ()
          }
        }
      }
      val_undefined
    }
    61U => {
      // set port
      if self.hidden(this, 9U) != val_true {
        let scheme = self.to_mbt_string(self.hidden(this, 1U))
        let raw_in = self.to_text(self.arg(a, 0U))
        self.poll_work(1UL + raw_in.length().to_uint64() / 8UL)
        let v = web_clean_url_input(raw_in)
        match web_parse_port(v, scheme) {
          Some(pt) =>
            self.with_root(this, (uroot) => {
              let ptv = self.web_checked_str(pt)
              self.set_hidden(self.rooted(uroot), 5U, ptv)
            })
          None => ()
        }
      }
      val_undefined
    }
    62U => {
      // set pathname
      if self.hidden(this, 9U) != val_true {
        let scheme = self.to_mbt_string(self.hidden(this, 1U))
        let raw_in = self.to_text(self.arg(a, 0U))
        self.poll_work(1UL + raw_in.length().to_uint64() / 8UL)
        let raw = web_clean_url_input(raw_in)
        let norm = web_normalize_pathname(raw, web_is_special_scheme(scheme))
        self.with_root(this, (uroot) => {
          let nv = self.web_checked_str(norm)
          self.set_hidden(self.rooted(uroot), 6U, nv)
        })
      }
      val_undefined
    }
    63U => {
      // set search
      let raw_in = self.to_text(self.arg(a, 0U))
      self.poll_work(1UL + raw_in.length().to_uint64() / 8UL)
      let raw = web_clean_url_input(raw_in)
      let clean = if raw.is_empty() || raw == "?" {
        ""
      } else if raw.has_prefix("?") {
        "?" + web_percent_encode_component(raw[1:raw.length()].to_owned(), 1)
      } else {
        "?" + web_percent_encode_component(raw, 1)
      }
      self.with_root(this, (uroot) => {
        let cv = self.web_checked_str(clean)
        self.set_hidden(self.rooted(uroot), 7U, cv)
        let sp = self.hidden(self.rooted(uroot), 10U)
        if self.is_state(sp, STATE_URL_SEARCH_PARAMS) {
          self.web_sp_populate_from_query(self.hidden(sp, 1U), clean)
        }
      })
      val_undefined
    }
    64U => {
      // set hash
      let raw_in = self.to_text(self.arg(a, 0U))
      self.poll_work(1UL + raw_in.length().to_uint64() / 8UL)
      let raw = web_clean_url_input(raw_in)
      let clean = if raw.is_empty() || raw == "#" {
        ""
      } else if raw.has_prefix("#") {
        "#" + web_percent_encode_component(raw[1:raw.length()].to_owned(), 2)
      } else {
        "#" + web_percent_encode_component(raw, 2)
      }
      self.with_root(this, (uroot) => {
        let cv = self.web_checked_str(clean)
        self.set_hidden(self.rooted(uroot), 8U, cv)
      })
      val_undefined
    }
    _ => val_undefined
  }
}

///|
fn Runtime::web_sp_call(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  if id == 70U {
    if self.new_target.is_undefined() {
      raise self.type_error(
        "Class constructor URLSearchParams cannot be invoked without 'new'",
      )
    }
    let proto = self.proto_from_new_target(P_URL_SEARCH_PARAMS)
    let arr = self.new_array([])
    return self.with_root(arr, (aroot) => {
      let init = self.arg(a, 0U)
      if !init.is_undefined() {
        if self.is_state(init, STATE_URL_SEARCH_PARAMS) {
          let src_arr = self.hidden(init, 1U)
          let n = self.array_len(src_arr.ix())
          for i = 0U; i < n; i = i + 1U {
            self.array_push_checked(
              self.rooted(aroot),
              self.get(src_arr, Key::index(i)),
            )
            if (i & 255U) == 255U {
              self.poll_work(64UL)
            }
          }
        } else if init.is_object() {
          let iter_fn = self.get_method(init, sym_at_iterator)
          if !iter_fn.is_undefined() {
            let it = self.iterate(init)
            let mut count = 0
            while true {
              match self.step(it) {
                None => break
                Some(pair) => {
                  try {
                    if !pair.is_object() {
                      raise self.type_error(
                        "URLSearchParams sequence entry must be a [key, value] pair",
                      )
                    }
                    let pair_items = self.iterate_to_vec(pair)
                    if pair_items.length() != 2 {
                      raise self.type_error(
                        "URLSearchParams sequence entry must have exactly 2 elements",
                      )
                    }
                    let ks = self.to_string(pair_items[0])
                    self.with_root(ks, (kroot) => {
                      let vs = self.to_string(pair_items[1])
                      self.with_root(vs, (vroot) => {
                        self.array_push_checked(
                          self.rooted(aroot),
                          self.rooted(kroot),
                        )
                        self.array_push_checked(
                          self.rooted(aroot),
                          self.rooted(vroot),
                        )
                      })
                    })
                  } catch {
                    Throw(e) => {
                      let _ = try {
                        self.close_iter(it)
                      } catch {
                        _ => ()
                      }
                      raise Throw(e)
                    }
                  }
                  count = count + 1
                  if (count & 63) == 0 {
                    self.poll_work(64UL)
                  }
                }
              }
            }
          } else {
            let keys = self.own_keys(init.ix())
            for i = 0; i < keys.length(); i = i + 1 {
              let k = keys[i]
              if k.is_symbol() {
                continue
              }
              match self.get_own(init.ix(), k) {
                Some(d) =>
                  if (d.flags & ENUMERABLE) != 0U {
                    let ks = self.key_value(k)
                    let v = self.get(init, k)
                    let vs = self.to_string(v)
                    self.with_root(ks, (kroot) => {
                      self.with_root(vs, (vroot) => {
                        self.array_push_checked(
                          self.rooted(aroot),
                          self.rooted(kroot),
                        )
                        self.array_push_checked(
                          self.rooted(aroot),
                          self.rooted(vroot),
                        )
                      })
                    })
                  }
                None => ()
              }
              if (i & 63) == 63 {
                self.poll_work(64UL)
              }
            }
          }
        } else {
          let qs = self.to_text(init)
          self.web_sp_populate_from_query(self.rooted(aroot), qs)
        }
      }
      self.new_state_object(proto, STATE_URL_SEARCH_PARAMS, [
        self.rooted(aroot),
        val_undefined,
      ])
    })
  }
  if id == 84U {
    // URLSearchParamsIterator.prototype.next
    let this = self.this_val(a)
    if !self.is_state(this, STATE_URL_SP_ITERATOR) {
      raise self.type_error("Illegal invocation")
    }
    let sp = self.hidden(this, 1U)
    if !self.is_state(sp, STATE_URL_SEARCH_PARAMS) {
      return self.iter_result(val_undefined, true)
    }
    let arr = self.hidden(sp, 1U)
    let idx = self.hidden(this, 2U).as_int()
    let mode = self.hidden(this, 3U).as_int()
    let total_pairs = u32i(self.array_len(arr.ix())) / 2
    if idx >= total_pairs {
      self.set_hidden(this, 1U, val_undefined)
      return self.iter_result(val_undefined, true)
    }
    self.set_hidden(this, 2U, Value::int(idx + 1))
    let k = self.get(arr, Key::index(i2u32(idx * 2)))
    let v = self.get(arr, Key::index(i2u32(idx * 2 + 1)))
    let item = if mode == 1 {
      k
    } else if mode == 2 {
      v
    } else {
      self.new_array([k, v])
    }
    return self.iter_result(item, false)
  }
  let this = self.this_val(a)
  if !self.is_state(this, STATE_URL_SEARCH_PARAMS) {
    raise self.type_error("Illegal invocation")
  }
  let arr = self.hidden(this, 1U)
  match id {
    71U => Value::int(u32i(self.array_len(arr.ix())) / 2)
    72U => {
      // append(name, value)
      if a.argc < 2U {
        raise self.type_error("URLSearchParams.append requires 2 arguments")
      }
      let ks = self.to_string(self.arg(a, 0U))
      self.with_root(ks, (kroot) => {
        let vs = self.to_string(self.arg(a, 1U))
        self.with_root(vs, (vroot) => {
          // Preflight full pair capacity so an error can never commit a half-pair.
          self.check_array_len(self.array_len(arr.ix()).to_uint64() + 2UL)
          self.array_push_checked(arr, self.rooted(kroot))
          self.array_push_checked(arr, self.rooted(vroot))
          self.web_sp_sync_owner(this)
        })
      })
      val_undefined
    }
    73U => {
      // delete(name, value?)
      if a.argc < 1U {
        raise self.type_error("URLSearchParams.delete requires at least 1 argument")
      }
      let name = self.to_text(self.arg(a, 0U))
      let has_val = a.argc >= 2U && !self.arg(a, 1U).is_undefined()
      let val_filter = if has_val { self.to_text(self.arg(a, 1U)) } else { "" }
      let n = u32i(self.array_len(arr.ix()))
      let kept : Array[Value] = []
      let mut i = 0
      while i + 1 < n {
        let kv = self.get(arr, Key::index(i2u32(i)))
        let vv = self.get(arr, Key::index(i2u32(i + 1)))
        let k_match = self.to_mbt_string(kv) == name
        let drop = k_match && (!has_val || self.to_mbt_string(vv) == val_filter)
        if !drop {
          kept.push(kv)
          kept.push(vv)
        }
        i = i + 2
        if (i & 255) == 0 {
          self.poll_work(64UL)
        }
      }
      self.web_replace_array(arr, kept)
      self.web_sp_sync_owner(this)
      val_undefined
    }
    74U => {
      // get(name)
      if a.argc < 1U {
        raise self.type_error("URLSearchParams.get requires 1 argument")
      }
      let name = self.to_text(self.arg(a, 0U))
      let n = u32i(self.array_len(arr.ix()))
      let mut i = 0
      while i + 1 < n {
        let kv = self.get(arr, Key::index(i2u32(i)))
        if self.to_mbt_string(kv) == name {
          return self.get(arr, Key::index(i2u32(i + 1)))
        }
        i = i + 2
        if (i & 255) == 0 {
          self.poll_work(64UL)
        }
      }
      val_null
    }
    75U => {
      // getAll(name)
      if a.argc < 1U {
        raise self.type_error("URLSearchParams.getAll requires 1 argument")
      }
      let name = self.to_text(self.arg(a, 0U))
      let out = self.new_array([])
      self.with_root(out, (oroot) => {
        let n = u32i(self.array_len(arr.ix()))
        let mut i = 0
        while i + 1 < n {
          let kv = self.get(arr, Key::index(i2u32(i)))
          if self.to_mbt_string(kv) == name {
            self.array_push_checked(
              self.rooted(oroot),
              self.get(arr, Key::index(i2u32(i + 1))),
            )
          }
          i = i + 2
          if (i & 255) == 0 {
            self.poll_work(64UL)
          }
        }
        self.rooted(oroot)
      })
    }
    76U => {
      // has(name, value?)
      if a.argc < 1U {
        raise self.type_error("URLSearchParams.has requires at least 1 argument")
      }
      let name = self.to_text(self.arg(a, 0U))
      let has_val = a.argc >= 2U && !self.arg(a, 1U).is_undefined()
      let val_filter = if has_val { self.to_text(self.arg(a, 1U)) } else { "" }
      let n = u32i(self.array_len(arr.ix()))
      let mut i = 0
      while i + 1 < n {
        let kv = self.get(arr, Key::index(i2u32(i)))
        if self.to_mbt_string(kv) == name {
          if !has_val ||
            self.to_mbt_string(self.get(arr, Key::index(i2u32(i + 1)))) ==
            val_filter {
            return val_true
          }
        }
        i = i + 2
        if (i & 255) == 0 {
          self.poll_work(64UL)
        }
      }
      val_false
    }
    77U => {
      // set(name, value)
      if a.argc < 2U {
        raise self.type_error("URLSearchParams.set requires 2 arguments")
      }
      let ks = self.to_string(self.arg(a, 0U))
      let name = self.to_mbt_string(ks)
      self.with_root(ks, (kroot) => {
        let vs = self.to_string(self.arg(a, 1U))
        self.with_root(vs, (vroot) => {
          let n = u32i(self.array_len(arr.ix()))
          let kept : Array[Value] = []
          let mut replaced = false
          let mut i = 0
          while i + 1 < n {
            let kv = self.get(arr, Key::index(i2u32(i)))
            let vv = self.get(arr, Key::index(i2u32(i + 1)))
            if self.to_mbt_string(kv) == name {
              if !replaced {
                kept.push(self.rooted(kroot))
                kept.push(self.rooted(vroot))
                replaced = true
              }
            } else {
              kept.push(kv)
              kept.push(vv)
            }
            i = i + 2
            if (i & 255) == 0 {
              self.poll_work(64UL)
            }
          }
          if !replaced {
            kept.push(self.rooted(kroot))
            kept.push(self.rooted(vroot))
          }
          self.check_array_len(kept.length().to_uint64())
          self.web_replace_array(arr, kept)
          self.web_sp_sync_owner(this)
        })
      })
      val_undefined
    }
    78U => {
      // sort() — stable sort by UTF-16 code units of key
      let n = u32i(self.array_len(arr.ix()))
      let pair_cnt = n / 2
      if pair_cnt > 1 {
        let items : Array[(String, Int, Value, Value)] = Array(capacity=pair_cnt)
        for p = 0; p < pair_cnt; p = p + 1 {
          let kv = self.get(arr, Key::index(i2u32(p * 2)))
          let vv = self.get(arr, Key::index(i2u32(p * 2 + 1)))
          items.push((self.to_mbt_string(kv), p, kv, vv))
          if (p & 127) == 127 {
            self.poll_work(64UL)
          }
        }
        items.sort_by(fn(x, y) {
          let c = compare_utf16(x.0, y.0)
          if c != 0 { c } else { x.1.compare(y.1) }
        })
        let sorted_vals : Array[Value] = Array(capacity=items.length() * 2)
        for item in items {
          sorted_vals.push(item.2)
          sorted_vals.push(item.3)
        }
        self.web_replace_array(arr, sorted_vals)
      }
      self.web_sp_sync_owner(this)
      val_undefined
    }
    79U => self.str(self.web_sp_serialize(arr))
    80U => {
      // forEach(callback, thisArg?)
      let cb = self.arg(a, 0U)
      if !self.is_callable(cb) {
        raise self.type_error("URLSearchParams.forEach callback must be a function")
      }
      let this_arg = self.arg(a, 1U)
      self.with_root(this, (sroot) => {
        let mut idx = 0
        while true {
          let cur_arr = self.hidden(self.rooted(sroot), 1U)
          let total = u32i(self.array_len(cur_arr.ix())) / 2
          if idx >= total {
            break
          }
          let k = self.get(cur_arr, Key::index(i2u32(idx * 2)))
          let v = self.get(cur_arr, Key::index(i2u32(idx * 2 + 1)))
          let _ = self.call(cb, this_arg, [v, k, self.rooted(sroot)])
          idx = idx + 1
          if (idx & 63) == 0 {
            self.poll_work(64UL)
          }
        }
      })
      val_undefined
    }
    81U | 82U | 83U => {
      let mode = if id == 81U { 0 } else if id == 82U { 1 } else { 2 }
      self.new_state_object(self.proto(P_URL_SP_ITERATOR), STATE_URL_SP_ITERATOR, [
        this,
        Value::int(0),
        Value::int(mode),
      ])
    }
    _ => val_undefined
  }
}

///|
fn compare_utf16(a : String, b : String) -> Int {
  let la = a.length()
  let lb = b.length()
  let lim = if la < lb { la } else { lb }
  for i = 0; i < lim; i = i + 1 {
    let ca = a.code_unit_at(i).to_int()
    let cb = b.code_unit_at(i).to_int()
    if ca != cb {
      return if ca < cb { -1 } else { 1 }
    }
  }
  if la < lb { -1 } else if la > lb { 1 } else { 0 }
}

// ============================================================================
// AbortController & AbortSignal
// ============================================================================

///|
fn Runtime::web_new_abort_signal(
  self : Runtime,
  proto : Value,
  aborted : Bool,
  reason : Value,
) -> Value {
  let r_root = self.root(reason)
  let p_root = self.root(proto)
  let listeners = self.new_array([])
  let l_root = self.root(listeners)
  let dependents = self.new_array([])
  let d_root = self.root(dependents)
  let sig = self.new_state_object(self.rooted(p_root), STATE_ABORT_SIGNAL, [
    Value::bool(aborted),
    self.rooted(r_root),
    val_null,
    self.rooted(l_root),
    self.rooted(d_root),
  ])
  self.unroot(d_root)
  self.unroot(l_root)
  self.unroot(p_root)
  self.unroot(r_root)
  sig
}

///|
fn Runtime::web_default_abort_reason(self : Runtime) -> Value {
  self.named_dom_error("AbortError", "This operation was aborted")
}

///|
fn Runtime::web_abort_fire(
  self : Runtime,
  sig : Value,
  reason : Value,
  depth : Int,
) -> Unit raise Throw {
  if !self.is_state(sig, STATE_ABORT_SIGNAL) {
    return
  }
  if self.hidden(sig, 1U) == val_true {
    return
  }
  if depth > 64 {
    raise self.range_error("AbortSignal propagation depth exceeded")
  }
  self.poll()
  self.with_root(sig, (sroot) => {
    self.with_root(reason, (rroot) => {
      let cur_sig = self.rooted(sroot)
      self.set_hidden(cur_sig, 1U, val_true)
      self.set_hidden(cur_sig, 2U, self.rooted(rroot))

      // Build minimal abort event object
      let ev = self.new_object()
      self.define_prop(ev, self.key("type"), self.str("abort"))
      self.define_prop(ev, self.key("target"), self.rooted(sroot))
      self.define_prop(ev, self.key("currentTarget"), self.rooted(sroot))
      self.define_prop(ev, self.key("bubbles"), val_false)
      self.define_prop(ev, self.key("cancelable"), val_false)
      self.define_prop(ev, self.key("defaultPrevented"), val_false)

      self.with_root(ev, (eroot) => {
        let err_box = self.new_array([])
        self.with_root(err_box, (ebroot) => {
          // 1. Invoke `onabort` handler if callable
          let onabort = self.hidden(self.rooted(sroot), 3U)
          if self.is_callable(onabort) {
            try {
              let _ = self.call(onabort, self.rooted(sroot), [self.rooted(eroot)])
            } catch {
              Throw(e) => {
                if self.terminated {
                  raise Throw(e)
                }
                if self.array_len(self.rooted(ebroot).ix()) == 0U {
                  self.array_push(self.rooted(ebroot), e)
                }
              }
            }
          }
          // 2. Snapshot listener list `[cb, once, ...]` in a GC-rooted VM array
          let larr = self.hidden(self.rooted(sroot), 4U)
          let n = u32i(self.array_len(larr.ix()))
          let snap_arr = self.new_array([])
          let kept : Array[Value] = []
          self.with_root(snap_arr, (snap_root) => {
            let mut i = 0
            while i + 1 < n {
              let cb = self.get(larr, Key::index(i2u32(i)))
              let once = self.get(larr, Key::index(i2u32(i + 1))) == val_true
              self.array_push(self.rooted(snap_root), cb)
              if !once {
                kept.push(cb)
                kept.push(val_false)
              }
              i = i + 2
            }
            self.web_replace_array(larr, kept)
            let snap_len = self.array_len(self.rooted(snap_root).ix())
            for si = 0U; si < snap_len; si = si + 1U {
              let cb = self.get(self.rooted(snap_root), Key::index(si))
              try {
                if self.is_callable(cb) {
                  let _ = self.call(cb, self.rooted(sroot), [self.rooted(eroot)])
                } else if cb.is_object() {
                  let he = self.get_str(cb, "handleEvent")
                  if self.is_callable(he) {
                    let _ = self.call(he, cb, [self.rooted(eroot)])
                  }
                }
              } catch {
                Throw(e) => {
                  if self.terminated {
                    raise Throw(e)
                  }
                  if self.array_len(self.rooted(ebroot).ix()) == 0U {
                    self.array_push(self.rooted(ebroot), e)
                  }
                }
              }
            }
          })
          // 3. Propagate to dependent signals created via AbortSignal.any() (GC-rooted snapshot)
          let deps = self.hidden(self.rooted(sroot), 5U)
          let dlen = self.array_len(deps.ix())
          let dep_arr = self.new_array([])
          self.with_root(dep_arr, (dep_root) => {
            for di = 0U; di < dlen; di = di + 1U {
              self.array_push(
                self.rooted(dep_root),
                self.get(deps, Key::index(di)),
              )
            }
            for di = 0U; di < dlen; di = di + 1U {
              let dep = self.get(self.rooted(dep_root), Key::index(di))
              try {
                self.web_abort_fire(dep, self.rooted(rroot), depth + 1)
              } catch {
                Throw(e) => {
                  if self.terminated {
                    raise Throw(e)
                  }
                  if self.array_len(self.rooted(ebroot).ix()) == 0U {
                    self.array_push(self.rooted(ebroot), e)
                  }
                }
              }
            }
          })
          if self.array_len(self.rooted(ebroot).ix()) > 0U {
            raise Throw(self.get(self.rooted(ebroot), Key::index(0U)))
          }
        })
      })
    })
  })
}

///|
fn Runtime::web_abort_controller(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  if id == 90U {
    if self.new_target.is_undefined() {
      raise self.type_error(
        "Class constructor AbortController cannot be invoked without 'new'",
      )
    }
    let proto = self.proto_from_new_target(P_ABORT_CONTROLLER)
    return self.with_root(proto, (proot) => {
      let sig = self.web_new_abort_signal(
        self.proto(P_ABORT_SIGNAL),
        false,
        val_undefined,
      )
      self.with_root(sig, (sroot) => {
        self.new_state_object(self.rooted(proot), STATE_ABORT_CONTROLLER, [
          self.rooted(sroot),
        ])
      })
    })
  }
  let this = self.this_val(a)
  if !self.is_state(this, STATE_ABORT_CONTROLLER) {
    raise self.type_error("Illegal invocation")
  }
  if id == 91U {
    return self.hidden(this, 1U)
  }
  // id == 92U: abort(reason?)
  let sig = self.hidden(this, 1U)
  if self.hidden(sig, 1U) != val_true {
    let arg0 = self.arg(a, 0U)
    let reason = if arg0.is_undefined() {
      self.web_default_abort_reason()
    } else {
      arg0
    }
    self.web_abort_fire(sig, reason, 0)
  }
  val_undefined
}

///|
fn Runtime::web_abort_signal(
  self : Runtime,
  id : UInt32,
  a : Args,
) -> Value raise Throw {
  if id == 100U {
    raise self.type_error("Illegal constructor")
  }
  if id == 101U {
    // AbortSignal.abort(reason?)
    let arg0 = self.arg(a, 0U)
    let reason = if arg0.is_undefined() {
      self.web_default_abort_reason()
    } else {
      arg0
    }
    return self.web_new_abort_signal(self.proto(P_ABORT_SIGNAL), true, reason)
  }
  if id == 102U {
    // AbortSignal.any(signals)
    if a.argc == 0U {
      raise self.type_error("AbortSignal.any requires 1 argument")
    }
    let items = self.iterate_to_vec(self.arg(a, 0U))
    let mut first_aborted_reason : Value? = None
    for s in items {
      if !self.is_state(s, STATE_ABORT_SIGNAL) {
        raise self.type_error("AbortSignal.any expects an iterable of AbortSignal objects")
      }
      if first_aborted_reason is None && self.hidden(s, 1U) == val_true {
        first_aborted_reason = Some(self.hidden(s, 2U))
      }
    }
    match first_aborted_reason {
      Some(r) =>
        return self.web_new_abort_signal(self.proto(P_ABORT_SIGNAL), true, r)
      None => {
        let composite = self.web_new_abort_signal(
          self.proto(P_ABORT_SIGNAL),
          false,
          val_undefined,
        )
        return self.with_root(composite, (croot) => {
          for s in items {
            let deps = self.hidden(s, 5U)
            self.array_push_checked(deps, self.rooted(croot))
          }
          self.rooted(croot)
        })
      }
    }
  }
  let this = self.this_val(a)
  if !self.is_state(this, STATE_ABORT_SIGNAL) {
    raise self.type_error("Illegal invocation")
  }
  match id {
    103U => self.hidden(this, 1U)
    104U => self.hidden(this, 2U)
    105U => self.hidden(this, 3U)
    106U => {
      let v = self.arg(a, 0U)
      self.set_hidden(this, 3U, if self.is_callable(v) { v } else { val_null })
      val_undefined
    }
    107U => {
      if self.hidden(this, 1U) == val_true {
        raise Throw(self.hidden(this, 2U))
      }
      val_undefined
    }
    108U => {
      // addEventListener(type, listener, options?)
      if a.argc < 2U {
        raise self.type_error("addEventListener requires at least 2 arguments")
      }
      let ev_type = self.to_text(self.arg(a, 0U))
      let listener = self.arg(a, 1U)
      if listener.is_nullish() {
        return val_undefined
      }
      if !self.is_callable(listener) && !listener.is_object() {
        raise self.type_error("Event listener must be a function or object")
      }
      let mut once = false
      let opts = self.arg(a, 2U)
      if opts.is_object() {
        once = self.truthy(self.get_str(opts, "once"))
      }
      if ev_type != "abort" {
        return val_undefined
      }
      let larr = self.hidden(this, 4U)
      let n = u32i(self.array_len(larr.ix()))
      let mut i = 0
      while i + 1 < n {
        if self.get(larr, Key::index(i2u32(i))) == listener {
          return val_undefined
        }
        i = i + 2
      }
      self.array_push_checked(larr, listener)
      self.array_push_checked(larr, Value::bool(once))
      val_undefined
    }
    109U => {
      // removeEventListener(type, listener)
      if a.argc < 2U {
        raise self.type_error("removeEventListener requires at least 2 arguments")
      }
      let ev_type = self.to_text(self.arg(a, 0U))
      let listener = self.arg(a, 1U)
      if ev_type != "abort" || listener.is_nullish() {
        return val_undefined
      }
      let larr = self.hidden(this, 4U)
      let n = u32i(self.array_len(larr.ix()))
      let kept : Array[Value] = []
      let mut i = 0
      while i + 1 < n {
        let cb = self.get(larr, Key::index(i2u32(i)))
        let once_v = self.get(larr, Key::index(i2u32(i + 1)))
        if cb != listener {
          kept.push(cb)
          kept.push(once_v)
        }
        i = i + 2
      }
      self.web_replace_array(larr, kept)
      val_undefined
    }
    110U => {
      // dispatchEvent(event)
      if a.argc < 1U || !self.arg(a, 0U).is_object() {
        raise self.type_error("dispatchEvent requires an event object")
      }
      let ev = self.arg(a, 0U)
      let ev_type = self.to_text(self.get_str(ev, "type"))
      if ev_type == "abort" {
        let larr = self.hidden(this, 4U)
        let n = u32i(self.array_len(larr.ix()))
        let snap_arr = self.new_array([])
        self.with_root(snap_arr, (snap_root) => {
          let mut i = 0
          while i + 1 < n {
            self.array_push(
              self.rooted(snap_root),
              self.get(larr, Key::index(i2u32(i))),
            )
            i = i + 2
          }
          let slen = self.array_len(self.rooted(snap_root).ix())
          for si = 0U; si < slen; si = si + 1U {
            let cb = self.get(self.rooted(snap_root), Key::index(si))
            if self.is_callable(cb) {
              let _ = self.call(cb, this, [ev])
            } else if cb.is_object() {
              let he = self.get_str(cb, "handleEvent")
              if self.is_callable(he) {
                let _ = self.call(he, cb, [ev])
              }
            }
          }
        })
      }
      val_true
    }
    _ => val_undefined
  }
}
