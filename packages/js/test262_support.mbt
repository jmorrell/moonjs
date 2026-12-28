// Test262 harness support ($262 object, print/$DONE tracking, negative error phase checks).
// Capability-clean: receives source/harnesses/fixtures as strings (no ambient FS access).
// Ported from .upstream/blood-browser/tests/test262/main.blood.

///|
fn t262_detach_mod(
  rt : Runtime,
  _id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let buffer = rt.arg({ base, argc }, 0U)
  try {
    rt.detach_array_buffer(buffer)
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = val_null
  true
}

///|
fn t262_print_mod(
  rt : Runtime,
  _id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let a : Args = { base, argc }
  let text = rt.arg(a, 0U)
  // A chain can call $DONE(error) and then $DONE(). Never erase a failure.
  let callee = rt.callee(a)
  let previous = rt.hidden(callee, 2U)
  if !previous.is_string() ||
    !rt.to_mbt_string(previous).has_prefix("Test262:AsyncTestFailure:") {
    rt.set_hidden(callee, 2U, text)
  }
  rt.ret = val_undefined
  true
}

///|
fn t262_harness_mod(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  if id == 4U {
    let o = rt.this_val({ base, argc })
    rt.ret = if rt.is_state(o, 399U) { rt.hidden(o, 1U) } else { val_undefined }
    return true
  }
  if id == 3U {
    let e = rt.new_error(P_TYPE_ERROR, "Abstract module source")
    return rt.threw(e)
  }
  if id == 2U {
    if rt.no_gc == 0U {
      rt.collect()
    }
    rt.ret = val_undefined
    return true
  }
  if id == 0U {
    let realm = i2u32(rt.realms.length())
    try {
      let _ = rt.create_realm()
    } catch {
      Throw(v) => return rt.threw(v)
    }
    let previous = rt.realm
    rt.realm = realm
    rt.ret = t262_install_harness(rt)
    rt.realm = previous
    return true
  }
  let src = rt.arg({ base, argc }, 0U)
  let value = try {
    let text = rt.to_text(src)
    rt.eval_script(text, "<evalScript>")
  } catch {
    Throw(v) => return rt.threw(v)
  }
  rt.ret = value
  true
}

///|
fn t262_install_harness(rt : Runtime) -> Value {
  let host = rt.new_object()
  let detach = rt.add_mod({ f: t262_detach_mod })
  let api = rt.add_mod({ f: t262_harness_mod })
  rt.install(host, detach, [def_method("detachArrayBuffer", 0U, len=1U)])
  rt.install(host, api, [
    def_method("createRealm", 0U),
    def_method("evalScript", 1U, len=1U),
    def_method("gc", 2U, safe=true),
  ])
  rt.define_prop(host, sym_global, rt.global())
  let proto = rt.new_object()
  rt.install(proto, api, [def_getter("@@toStringTag", 4U, flags=CONFIGURABLE)])
  let source = rt.new_ctor(api, 3U, "AbstractModuleSource", 0U, proto)
  rt.define_prop(host, rt.key("AbstractModuleSource"), source)
  let source_sub_proto = rt.new_object_with(proto, CLASS_OBJECT, 0U)
  rt.add_module_object(
    "<module source>",
    rt.new_state_object(source_sub_proto, 399U, [rt.str("ModuleSource")]),
  )
  let dda = rt.new_object_with(rt.proto(P_OBJECT), CLASS_HOST_ALL, 2U)
  rt.set_hidden(dda, 0U, Value::raw(0UL))
  rt.define_prop(host, rt.key("IsHTMLDDA"), dda)
  rt.define_global("$262", host)
  host
}

///|
/// Execute a single Test262 test case (or eval case) in a fresh sandboxed Runtime.
/// Returns `"pass"`, `"result: ..."`, `"limit"`, `"parse: ..."`, `"throw: ..."`,
/// `"harness: ..."`, `"expected ..."`, or `"async: ..."`.
pub fn run_test262_case(
  source : String,
  url : String,
  mode : String,
  phase : String,
  expected : String,
  is_async : Bool,
  harnesses : ArrayView[(String, String)],
  fixtures : ArrayView[(String, String)],
  binary_fixtures? : ArrayView[(String, Bytes)] = [],
  max_steps? : UInt64 = 100_000_000UL,
  heap_limit? : Int = 67_108_864,
  clock? : (() -> Double)? = None,
) -> String {
  let src = if mode == "strict" { "\"use strict\";\n" + source } else { source }
  let goal = if mode == "module" {
    @parse.Goal::Module
  } else {
    @parse.Goal::Script
  }
  let bytes = string_to_wtf8_bytes(src)
  let tree = try {
    @parse.parse(bytes, goal, @parse.Options::new(web_compat=true))
  } catch {
    @parse.SyntaxError(message~, ..) => {
      if (phase == "parse" || phase == "early") && expected == "SyntaxError" {
        return "pass"
      }
      return "parse: \{message}"
    }
  }
  if phase == "parse" || phase == "early" {
    return "expected early error"
  }
  let limits = {
    ..SandboxLimits::default(),
    max_steps,
    heap_limit,
  }
  let rt = Runtime::new(limits~)
  rt.bypass_array_cap = true
  rt.set_clock(clock)
  let pm = rt.add_mod({ f: t262_print_mod })
  let printer = rt.new_native_with(pm, 0U, "print", 1U, [val_undefined])
  rt.define_global("print", printer)
  let _ = t262_install_harness(rt)
  for i = 0; i < harnesses.length(); i = i + 1 {
    let (hname, hsrc) = harnesses[i]
    try {
      let _ = rt.eval_script(hsrc, hname)
    } catch {
      Throw(v) => return "harness: \{rt.format_uncaught(v)}"
    }
  }
  for i = 0; i < fixtures.length(); i = i + 1 {
    let (furl, fsrc) = fixtures[i]
    rt.add_module_source(furl, fsrc)
  }
  for i = 0; i < binary_fixtures.length(); i = i + 1 {
    let (furl, fbytes) = binary_fixtures[i]
    rt.add_module_bytes(furl, fbytes)
  }
  let mut at_resolution = mode == "module"
  let ctor = if expected.length() > 0 {
    try {
      rt.get_str(rt.global(), expected)
    } catch {
      _ => val_undefined
    }
  } else {
    val_undefined
  }
  let value = try {
    let v = rt.eval_program(tree, url)
    let _ = rt.root(v)
    at_resolution = false
    rt.run_jobs()
    if mode == "module" {
      if rt.class_of(v) != CLASS_PROMISE {
        return "missing evaluation promise"
      }
      let state = rt.hidden(v, 0U).bits
      if state == 0UL {
        return "module pending"
      }
      if state == 2UL {
        raise Throw(rt.hidden(v, 1U))
      }
    }
    v
  } catch {
    Throw(v) => {
      if rt.terminated {
        return "limit"
      }
      let stage = if at_resolution { "resolution" } else { "runtime" }
      if phase == stage && v.is_object() && ctor.is_object() {
        let actual = try {
          rt.get(v, sym_constructor)
        } catch {
          _ => val_undefined
        }
        if actual == ctor {
          return "pass"
        }
      }
      return "throw: \{rt.format_uncaught(v)}"
    }
  }
  if mode == "eval" {
    let text = try {
      rt.to_text(value)
    } catch {
      _ => "<unprintable>"
    }
    return "result: \{text}"
  }
  if phase.length() > 0 {
    return "expected \{phase} \{expected}"
  }
  if is_async {
    let done = rt.hidden(printer, 2U)
    if !done.is_string() {
      return "async incomplete"
    }
    let status = rt.to_mbt_string(done)
    if status != "Test262:AsyncTestComplete" {
      return "async: \{status}"
    }
  }
  "pass"
}
