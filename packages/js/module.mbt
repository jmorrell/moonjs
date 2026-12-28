// ECMAScript Modules: static/dynamic import, live bindings, cyclic SCC evaluation,
// top-level await, deferred namespaces, import.meta, JSON & text modules.
// Sandboxed: resolves exclusively from explicitly supplied in-memory module sources.
// Ported from .upstream/blood-browser/pkg/engine/js/module.blood.

fn Runtime::adjust_module_bytes(
  self : Runtime,
  prev : UInt64,
  next : UInt64,
) -> Unit {
  if next >= prev {
    let delta = next - prev
    self.module_bytes = self.module_bytes + delta
    self.live_bytes = self.live_bytes + delta
  } else {
    let delta = prev - next
    self.module_bytes = if delta >= self.module_bytes {
      0UL
    } else {
      self.module_bytes - delta
    }
    self.live_bytes = if delta >= self.live_bytes {
      0UL
    } else {
      self.live_bytes - delta
    }
  }
  self.charge(0UL)
}

///|
/// Supply a prefetched module source explicitly. The map is local to this
/// Runtime and grants JS zero ambient filesystem or network authority.
pub fn Runtime::add_module_source(
  self : Runtime,
  url : String,
  source : String,
  strip_types? : Bool? = None,
) -> Unit {
  let prev = match self.modules.sources.get(url) {
    Some(old) => (old.length() + url.length()).to_uint64() * 2UL
    None => 0UL
  }
  let next = (source.length() + url.length()).to_uint64() * 2UL
  self.adjust_module_bytes(prev, next)
  self.modules.sources.set(url, source)
  match strip_types {
    Some(v) => self.modules.strip_types_overrides.set(url, v)
    None => self.modules.strip_types_overrides.remove(url)
  }
}

///|
/// Supply raw bytes for `import ... with { type: "bytes" }`.
pub fn Runtime::add_module_bytes(
  self : Runtime,
  url : String,
  data : Bytes,
) -> Unit {
  let prev = match self.modules.binary.get(url) {
    Some(old) => old.length().to_uint64() + url.length().to_uint64() * 2UL
    None => 0UL
  }
  let next = data.length().to_uint64() + url.length().to_uint64() * 2UL
  self.adjust_module_bytes(prev, next)
  self.modules.binary.set(url, data)
}

///|
/// Supply a pre-parsed ES module program for a given URL.
pub fn Runtime::add_module_program(
  self : Runtime,
  url : String,
  program : @parse.Program,
) -> Unit {
  if program.is_module {
    self.modules.parsed.set(url, program)
  }
}

///|
/// Supply a host-provided source object for `import source ...` / `import.source(...)`.
pub fn Runtime::add_module_object(
  self : Runtime,
  specifier : String,
  source : Value,
) -> Unit {
  self.modules.source_objects.set(specifier, source)
}

///|
/// Return whether a module source has already been supplied for `url`.
pub fn Runtime::has_module_source(self : Runtime, url : String) -> Bool {
  self.modules.sources.contains(url)
}

///|
/// Install an optional host specifier resolver `(referrer_url, specifier) -> String?`
/// (e.g. WHATWG Import Maps). Returning `Some("")` explicitly rejects resolution;
/// returning `None` falls back to default relative/absolute URL resolution.
pub fn Runtime::set_module_resolver(
  self : Runtime,
  resolver : ((String, String) -> String?)?,
) -> Unit {
  self.modules.resolver = resolver
}

///|
/// Install an optional async dynamic `import()` loader `(token, url, is_json) -> Bool`.
/// Returning `true` keeps the `import()` Promise pending until the host calls
/// `resolve_dynamic_import(token)` or `reject_dynamic_import(token, msg)`.
pub fn Runtime::set_dynamic_import_loader(
  self : Runtime,
  loader : ((Int, String, Bool) -> Bool)?,
) -> Unit {
  self.modules.import_loader = loader
}

///|
/// Parse an ES module's static `import` / `export ... from` specifiers without
/// executing code, returning `(specifier, is_json)` pairs.
pub fn Runtime::parse_module_requests(
  self : Runtime,
  source : String,
  strip_types? : Bool = self.strip_types,
) -> Array[(String, Bool)] {
  let bytes = string_to_wtf8_bytes(source)
  let tree = try {
    self.parse_source(
      bytes,
      @parse.Goal::Module,
      @parse.Options::new(strip_types~),
      "<module-scan>",
      with_source_error=false,
    )
  } catch {
    Throw(_) => return []
  }
  let out : Array[(String, Bool)] = []
  for i = 0; i < tree.requests.length(); i = i + 1 {
    let req = tree.requests[i]
    if req.phase == @parse.F_SOURCE {
      continue
    }
    let spec = tree.str_to_string(req.specifier)
    let attrs = tree.list(req.attributes)
    let is_json = attrs.length() == 2 &&
      tree.str_to_string(attrs[0]) == "type" &&
      tree.str_to_string(attrs[1]) == "json"
    out.push((spec, is_json))
  }
  out
}

///|
/// Complete a pending host-loaded dynamic `import()` once the module and its
/// transitive static dependencies have been supplied via `add_module_source`.
pub fn Runtime::resolve_dynamic_import(
  self : Runtime,
  token : Int,
) -> Bool raise JsError {
  match self.modules.pending_imports.get(token) {
    None => false
    Some(pi) => {
      self.modules.pending_imports.remove(token)
      let prev_realm = self.realm
      self.realm = pi.realm
      let root = self.root(pi.promise)
      try {
        self.fulfill_import(self.rooted(root), pi.url, pi.json, pi.phase)
      } catch {
        Throw(v) => {
          if self.terminated {
            self.abandon_promise(self.rooted(root), v)
            self.unroot(root)
            self.realm = prev_realm
            let err = self.to_js_error(v)
            self.finalize_abrupt_turn("Dynamic import terminated")
            raise err
          }
          self.reject(self.rooted(root), v)
        }
      }
      self.unroot(root)
      self.realm = prev_realm
      true
    }
  }
}

///|
/// Reject a pending host-loaded dynamic `import()` with a `TypeError`.
pub fn Runtime::reject_dynamic_import(
  self : Runtime,
  token : Int,
  message : String,
) -> Bool {
  match self.modules.pending_imports.get(token) {
    None => false
    Some(pi) => {
      self.modules.pending_imports.remove(token)
      let prev_realm = self.realm
      self.realm = pi.realm
      let root = self.root(pi.promise)
      let safe = self.check_host_error_message(message)
      let err = self.new_error(P_TYPE_ERROR, safe)
      self.reject(self.rooted(root), err)
      self.unroot(root)
      self.realm = prev_realm
      true
    }
  }
}

///|
/// Parse, link, and start evaluating an ES module from source text.
/// Returns the evaluation Promise; the caller drains jobs with `run_jobs()`.
pub fn Runtime::run_module(
  self : Runtime,
  source : String,
  url : String,
  inline? : Bool = false,
  strip_types? : Bool? = None,
) -> Value raise Throw {
  self.poll()
  match strip_types {
    Some(v) => self.modules.strip_types_overrides.set(url, v)
    None => self.modules.strip_types_overrides.remove(url)
  }
  let id = self.load_graph(url, false, Some(source), inline)
  self.evaluate_graph(id)
}

///|
/// Link and evaluate a pre-parsed ES module `@parse.Program`.
fn Runtime::run_module_program(
  self : Runtime,
  tree : @parse.Program,
  name : String,
) -> Value raise Throw {
  if !tree.is_module {
    raise self.type_error("Not a module")
  }
  let inline = name == ""
  self.add_module_program(name, tree)
  let id = self.load_graph(name, false, None, inline)
  self.evaluate_graph(id)
}

///|
fn mod_has_scheme(s : String) -> Bool {
  let len = s.length()
  if len == 0 {
    return false
  }
  let c0 = s.code_unit_at(0).to_int()
  if !((c0 >= 65 && c0 <= 90) || (c0 >= 97 && c0 <= 122)) {
    return false
  }
  for i = 1; i < len; i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c == 58 {
      return true
    }
    let ok = (c >= 65 && c <= 90) ||
      (c >= 97 && c <= 122) ||
      (c >= 48 && c <= 57) ||
      c == 43 ||
      c == 45 ||
      c == 46
    if !ok {
      return false
    }
  }
  false
}

///|
fn mod_find_char(s : String, target : Int, start : Int) -> Int {
  for i = start; i < s.length(); i = i + 1 {
    if s.code_unit_at(i).to_int() == target {
      return i
    }
  }
  -1
}

///|
fn mod_last_slash(s : String) -> Int {
  let mut i = s.length()
  while i > 0 {
    i = i - 1
    if s.code_unit_at(i).to_int() == 47 {
      return i
    }
  }
  -1
}

///|
fn mod_normalize_path(path : String, leading_slash : Bool) -> String {
  let segs : Array[String] = []
  let len = path.length()
  let mut start = 0
  let mut trailing_slash = false
  for i = 0; i <= len; i = i + 1 {
    if i == len || path.code_unit_at(i).to_int() == 47 {
      let seg = path[start:i].to_owned()
      if seg == "" || seg == "." {
        if i == len && len > 0 && path.code_unit_at(len - 1).to_int() == 47 {
          trailing_slash = true
        }
      } else if seg == ".." {
        if segs.length() > 0 && segs[segs.length() - 1] != ".." {
          segs.truncate(segs.length() - 1)
        } else if !leading_slash {
          segs.push("..")
        }
        if i == len {
          trailing_slash = true
        }
      } else {
        segs.push(seg)
        trailing_slash = false
      }
      start = i + 1
    }
  }
  let sb = StringBuilder()
  if leading_slash {
    sb.write_char('/')
  }
  for i = 0; i < segs.length(); i = i + 1 {
    if i > 0 {
      sb.write_char('/')
    }
    sb.write_string(segs[i])
  }
  if trailing_slash && segs.length() > 0 {
    sb.write_char('/')
  }
  sb.to_string()
}

///|
fn mod_split_suffix(s : String) -> (String, String) {
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c == 63 || c == 35 {
      return (s[:i].to_owned(), s[i:].to_owned())
    }
  }
  (s, "")
}

///|
fn Runtime::resolve_url(self : Runtime, from : String, name : String) -> String? {
  if !name.has_prefix("/") && !name.has_prefix("./") && !name.has_prefix("../") {
    if mod_has_scheme(name) ||
      self.modules.sources.contains(name) ||
      self.modules.parsed.contains(name) ||
      self.modules.source_objects.contains(name) {
      return Some(name)
    }
    return None
  }
  let (name_path, name_suffix) = mod_split_suffix(name)
  let (from_no_suffix, _) = mod_split_suffix(from)
  let scheme_sep = match from_no_suffix.find("://") {
    Some(idx) => idx
    None => -1
  }
  if scheme_sep >= 0 {
    let auth_start = scheme_sep + 3
    let path_start = mod_find_char(from_no_suffix, 47, auth_start)
    let origin = if path_start >= 0 {
      from_no_suffix[:path_start].to_owned()
    } else {
      from_no_suffix
    }
    let base_path = if path_start >= 0 {
      from_no_suffix[path_start:].to_owned()
    } else {
      "/"
    }
    let combined = if name_path.has_prefix("/") {
      name_path
    } else {
      let slash = mod_last_slash(base_path)
      let dir = if slash >= 0 { base_path[:slash + 1].to_owned() } else { "/" }
      "\{dir}\{name_path}"
    }
    let norm = mod_normalize_path(combined, true)
    return Some("\{origin}\{norm}\{name_suffix}")
  }
  if name_path.has_prefix("/") {
    return Some("\{mod_normalize_path(name_path, true)}\{name_suffix}")
  }
  let leading = from_no_suffix.has_prefix("/")
  let slash = mod_last_slash(from_no_suffix)
  let dir = if slash >= 0 {
    from_no_suffix[:slash + 1].to_owned()
  } else {
    ""
  }
  let norm = "\{mod_normalize_path("\{dir}\{name_path}", leading)}\{name_suffix}"
  if !self.modules.sources.contains(norm) &&
    !self.modules.parsed.contains(norm) &&
    (self.modules.sources.contains(name) || self.modules.parsed.contains(name)) {
    return Some(name)
  }
  Some(norm)
}

///|
fn Runtime::resolve_import(
  self : Runtime,
  unit : UInt32,
  name : String,
) -> String? {
  let from = match self.units[u32i(unit)].referrer {
    Some(f) => f
    None => self.units[u32i(unit)].name
  }
  match self.modules.resolver {
    Some(f) =>
      match f(from, name) {
        Some(url) => return if url.is_empty() { None } else { Some(url) }
        None => ()
      }
    None => ()
  }
  self.resolve_url(from, name)
}

///|
fn Runtime::module_source(
  self : Runtime,
  url : String,
  _json : Bool,
) -> String raise Throw {
  match self.modules.sources.get(url) {
    Some(src) => src
    None =>
      raise self.type_error(
        "Failed to fetch dynamically imported module: \{url}",
      )
  }
}

///|
fn Runtime::parse_module(
  self : Runtime,
  src : String,
  url : String,
  json : Bool,
  ns_override : Value?,
  default_override : Value?,
) -> UInt32 raise Throw {
  let bytes = if json || default_override is Some(_) {
    []
  } else {
    string_to_wtf8_bytes(src)
  }
  let strip_types = match self.modules.strip_types_overrides.get(url) {
    Some(v) => v
    None => self.strip_types
  }
  let tree = self.parse_source(
    bytes,
    @parse.Goal::Module,
    @parse.Options::new(strip_types~),
    url,
    with_source_error=true,
  )
  self.record_module(tree, url, json, src, ns_override, default_override)
}

///|
fn Runtime::record_module(
  self : Runtime,
  tree : @parse.Program,
  url : String,
  json : Bool,
  src : String,
  ns_override : Value?,
  default_override : Value?,
) -> UInt32 raise Throw {
  if self.modules.dispatcher == NIL {
    let m = self.add_mod({ f: module_dispatch })
    self.modules.dispatcher = m
  }
  let unit = i2u32(self.units.length())
  tree.funcs[0].is_async = tree.has_top_await
  let _ = self.link_unit(tree, url)
  let id = i2u32(self.modules.entries.length())
  let lexical = self.realms[u32i(self.realm)].lexical
  let env = self.new_object_with(val_null, CLASS_ENV, 3U)
  self.set_hidden(env, 0U, lexical)
  let ns = match ns_override {
    Some(s) => s
    None => {
      let obj = self.new_object_with(val_null, CLASS_MODULE, 1U)
      self.set_hidden(obj, 0U, Value::raw(id.to_uint64()))
      self.stop_extending(obj.ix())
      obj
    }
  }
  let meta = self.new_object_with(val_null, CLASS_OBJECT, 0U)
  let location = self.str(url)
  self.define_prop(meta, sym_url, location)
  let resolver = self.new_native_with(
    self.modules.dispatcher,
    5U,
    "resolve",
    1U,
    [Value::raw(unit.to_uint64())],
  )
  let resolve_key = self.key("resolve")
  self.define_prop(meta, resolve_key, resolver)
  // Parse JSON payload BEFORE allocating the promise or pushing the module entry
  // so malformed JSON modules never leak module-table slots or pending promises.
  let parsed_default : Value? = match default_override {
    Some(value) => Some(value)
    None =>
      if json {
        let bytes = string_to_wtf8_bytes(src)
        Some(self.json_parse(bytes, val_undefined))
      } else {
        None
      }
  }
  // Like each unit's literals, the module graph lives until realm teardown.
  // Evaluation promises are allocated lazily on evaluation so link failures
  // never leak pending-promise quota.
  self.consts.push(env)
  self.consts.push(ns)
  self.consts.push(meta)
  let is_synthetic_default = json || default_override is Some(_)
  self.modules.entries.push({
    unit,
    env,
    deferred: val_undefined,
    ns,
    meta,
    promise: val_undefined,
    async_promise: val_undefined,
    json: is_synthetic_default,
    deps: [],
    explicit: Map([]),
    stars: [],
    exports: Map([]),
    names: [],
    linked: false,
    started: false,
    visiting: false,
    ancestor: NIL,
    cycle_root: NIL,
    pending: 0U,
    eval_gen: 0UL,
    failure: val_empty,
  })
  self.modules.by_unit.set(unit, id)
  // Index explicit exports once.
  let exports_len = self.units[u32i(unit)].tree.exports.length()
  for i = 0; i < exports_len; i = i + 1 {
    let e = self.units[u32i(unit)].tree.exports[i]
    if e.name == NIL {
      self.modules.entries[u32i(id)].stars.push(e.module_idx)
    } else {
      let k = self.unit_key(unit, e.name)
      self.modules.entries[u32i(id)].explicit.set(k.bits, i2u32(i))
    }
  }
  match parsed_default {
    Some(value) => self.define_flags(env, sym_default, value, 0U)
    None => ()
  }
  id
}

///|
fn module_key(realm : UInt32, url : String, json : Bool) -> String {
  if json {
    "\{realm}:json:\{url}"
  } else {
    "\{realm}:js:\{url}"
  }
}

///|
// Publish a record before descending. Cyclic edges then name exactly the
// same environment, even before a single declaration has executed.
fn Runtime::fetch_graph(
  self : Runtime,
  url : String,
  json : Bool,
  entry : String?,
  inline : Bool,
  depth : UInt32,
) -> UInt32 raise Throw {
  let key = module_key(self.realm, url, json)
  if !inline {
    match self.modules.ids.get(key) {
      Some(id) => {
        let error = self.modules.entries[u32i(id)].failure
        if !error.is_empty() {
          raise Throw(error)
        }
        return id
      }
      None => ()
    }
  }
  if depth > 192U || self.modules.entries.length() >= 8192 {
    raise self.range_error("Module graph limit")
  }
  self.poll()
  let address = if inline { "" } else { url }
  let id = match entry {
    Some(src) => self.parse_module(src, url, json, None, None)
    None =>
      if !json && self.modules.parsed.contains(address) {
        match self.modules.parsed.get(address) {
          Some(tree) => {
            self.modules.parsed.remove(address)
            self.record_module(tree, url, false, "", None, None)
          }
          None => raise self.type_error("Missing module")
        }
      } else {
        let text = self.module_source(url, json)
        self.parse_module(text, url, json, None, None)
      }
  }
  if !inline {
    self.modules.ids.set(key, id)
  }
  let unit = self.modules.entries[u32i(id)].unit
  let req_len = self.units[u32i(unit)].tree.requests.length()
  for i = 0; i < req_len; i = i + 1 {
    let req = self.units[u32i(unit)].tree.requests[i]
    let spec_val = self.unit_name(unit, req.specifier)
    let name = self.to_mbt_string(spec_val)
    if req.phase == @parse.F_SOURCE {
      let source = self.resolve_source_module(unit, name)
      let cache = "\{self.realm}:source:\{name}"
      let dep = match self.modules.ids.get(cache) {
        Some(old) => old
        None => {
          let fresh = self.parse_module("", name, false, Some(source), None)
          self.modules.ids.set(cache, fresh)
          fresh
        }
      }
      self.modules.entries[u32i(id)].deps.push(dep)
      continue
    }
    let child = match self.resolve_import(unit, name) {
      Some(c) => c
      None => raise self.type_error("Cannot resolve \{name}")
    }
    let attrs = self.units[u32i(unit)].tree.list(req.attributes)
    if attrs.length() == 2 &&
      self.units[u32i(unit)].tree.str_to_string(attrs[0]) == "type" {
      let kind = self.units[u32i(unit)].tree.str_to_string(attrs[1])
      if kind == "text" || kind == "bytes" {
        let dep = self.data_module(child, kind == "bytes")
        self.modules.entries[u32i(id)].deps.push(dep)
        continue
      }
    }
    let as_json = !attrs.is_empty()
    if as_json &&
      (
        attrs.length() != 2 ||
        self.units[u32i(unit)].tree.str_to_string(attrs[0]) != "type" ||
        self.units[u32i(unit)].tree.str_to_string(attrs[1]) != "json"
      ) {
      raise self.syntax_error("Unsupported import attributes")
    }
    let dep = self.fetch_graph(child, as_json, None, false, depth + 1U)
    self.modules.entries[u32i(id)].deps.push(dep)
  }
  id
}

///|
fn Runtime::resolve_source_module(
  self : Runtime,
  referrer : UInt32,
  name : String,
) -> Value raise Throw {
  match self.modules.source_objects.get(name) {
    Some(s) => s
    None =>
      match self.resolve_import(referrer, name) {
        Some(child) if self.modules.sources.contains(child) ||
          self.modules.parsed.contains(child) ||
          self.modules.ids.contains(module_key(self.realm, child, false)) =>
          raise self.syntax_error("Source unavailable for JavaScript module")
        _ => raise self.type_error("Cannot resolve \{name}")
      }
  }
}

///|
fn Runtime::load_graph(
  self : Runtime,
  url : String,
  json : Bool,
  entry : String?,
  inline : Bool,
) -> UInt32 raise Throw {
  if self.modules.dispatcher == NIL {
    let m = self.add_mod({ f: module_dispatch })
    self.modules.dispatcher = m
  }
  let first = self.modules.entries.length()
  let id = try {
    self.fetch_graph(url, json, entry, inline, 0U)
  } catch {
    Throw(v) => {
      if self.terminated {
        // Never poison module caches with transient termination/cancellation errors:
        // roll back every entry created during this interrupted fetch.
        let remove_keys : Array[String] = []
        self.modules.ids.each(fn(k, mid) {
          if u32i(mid) >= first {
            remove_keys.push(k)
          }
        })
        for i = 0; i < remove_keys.length(); i = i + 1 {
          self.modules.ids.remove(remove_keys[i])
        }
        for i = first; i < self.modules.entries.length(); i = i + 1 {
          let rec = self.modules.entries[i]
          self.modules.by_unit.remove(rec.unit)
          self.abandon_promise(rec.promise, v)
        }
        self.modules.entries.truncate(first)
        raise Throw(v)
      }
      // Only incomplete records failed to fetch. A valid dependency
      // of a broken importer can still be imported independently.
      let mut keep = false
      for i = first; i < self.modules.entries.length(); i = i + 1 {
        let unit = self.modules.entries[i].unit
        if self.modules.entries[i].deps.length() !=
          self.units[u32i(unit)].tree.requests.length() {
          self.modules.entries[i].failure = v
          self.abandon_promise(self.modules.entries[i].promise, v)
          keep = true
        }
      }
      if keep {
        self.consts.push(v)
      }
      raise Throw(v)
    }
  }
  if self.modules.entries[u32i(id)].linked {
    return id
  }
  let order : Array[UInt32] = []
  let seen : Set[UInt32] = Set([])
  self.link_order(id, seen, order, 0U)
  for i = 0; i < order.length(); i = i + 1 {
    self.make_namespace(order[i])
  }
  // A previous attempt can have prepared a cycle but failed to resolve
  // one import. Do not publish any of it for evaluation until all link.
  for i = 0; i < order.length(); i = i + 1 {
    let mod_id = order[i]
    try {
      self.instantiate(mod_id)
    } catch {
      Throw(v) => {
        self.modules.entries[u32i(mod_id)].failure = v
        self.abandon_promise(self.modules.entries[u32i(mod_id)].promise, v)
        self.consts.push(v)
        raise Throw(v)
      }
    }
  }
  for i = 0; i < order.length(); i = i + 1 {
    self.modules.entries[u32i(order[i])].linked = true
  }
  id
}

///|
fn Runtime::link_order(
  self : Runtime,
  id : UInt32,
  seen : Set[UInt32],
  order : Array[UInt32],
  depth : UInt32,
) -> Unit raise Throw {
  if self.modules.entries[u32i(id)].linked || seen.contains(id) {
    return
  }
  seen.insert(id)
  if depth > 192U {
    raise self.range_error("Module graph limit")
  }
  let failure = self.modules.entries[u32i(id)].failure
  if !failure.is_empty() {
    raise Throw(failure)
  }
  let deps_len = self.modules.entries[u32i(id)].deps.length()
  for i = 0; i < deps_len; i = i + 1 {
    let child = self.modules.entries[u32i(id)].deps[i]
    self.link_order(child, seen, order, depth + 1U)
  }
  order.push(id)
}

///|
#derive(Eq, Hash)
priv struct ResolvePair {
  id : UInt32
  name : UInt64
}

///|
// NIL target means ambiguous. Key zero means the namespace itself and
// cannot collide with an interned key, even the empty string or index 0.
fn Runtime::resolve_export(
  self : Runtime,
  id : UInt32,
  key : Key,
  seen : Set[ResolvePair],
  depth : UInt32,
) -> ExportSlot? {
  let pair : ResolvePair = { id, name: key.bits }
  if depth > 256U || seen.contains(pair) {
    return None
  }
  seen.insert(pair)
  let rec = self.modules.entries[u32i(id)]
  if rec.json {
    if key == sym_default {
      return Some({ target: id, key })
    }
    return None
  }
  let u = rec.unit
  match rec.explicit.get(key.bits) {
    Some(i) => {
      let e = self.units[u32i(u)].tree.exports[u32i(i)]
      if e.module_idx == NIL {
        let name = self.units[u32i(u)].tree.bindings[u32i(e.binding)].name
        return Some({ target: id, key: self.unit_key(u, name) })
      }
      let target = rec.deps[u32i(e.module_idx)]
      if e.whole {
        let deferred = self.units[u32i(u)].tree.requests[u32i(e.module_idx)].phase ==
          @parse.F_DEFER
        return Some({ target, key: { bits: if deferred { 1UL } else { 0UL } } })
      }
      return self.resolve_export(
        target,
        self.unit_key(u, e.import_name),
        seen,
        depth + 1U,
      )
    }
    None => ()
  }
  if key == sym_default {
    return None
  }
  let mut result : ExportSlot? = None
  for i = 0; i < rec.stars.length(); i = i + 1 {
    let target = rec.deps[u32i(rec.stars[i])]
    match self.resolve_export(target, key, seen, depth + 1U) {
      Some(slot) => {
        match result {
          Some(prev) =>
            if prev != slot {
              return Some({ target: NIL, key })
            }
          None => ()
        }
        result = Some(slot)
      }
      None => ()
    }
  }
  result
}

///|
fn Runtime::collect_exports(
  self : Runtime,
  id : UInt32,
  seen : Set[UInt32],
  names : Set[UInt64],
  depth : UInt32,
) -> Unit {
  if depth > 256U || seen.contains(id) {
    return
  }
  seen.insert(id)
  let rec = self.modules.entries[u32i(id)]
  let u = rec.unit
  if depth == 0U && rec.json {
    names.insert(sym_default.bits)
  }
  let exports_len = self.units[u32i(u)].tree.exports.length()
  for i = 0; i < exports_len; i = i + 1 {
    let e = self.units[u32i(u)].tree.exports[i]
    if e.name == NIL {
      self.collect_exports(
        rec.deps[u32i(e.module_idx)],
        seen,
        names,
        depth + 1U,
      )
    } else {
      let k = self.unit_key(u, e.name)
      if depth == 0U || k != sym_default {
        names.insert(k.bits)
      }
    }
  }
}

///|
/// The scope and name behind the getter of an imported name; 0 for anything else.
fn Runtime::import_source(self : Runtime, v : Value) -> (UInt32, Key) {
  let none : (UInt32, Key) = (0U, { bits: 0UL })
  let f : Value = { bits: self.heap[u32i(v.ix() + 1U)] }
  if self.class_of(f) != CLASS_NATIVE ||
    (self.heap[u32i(f.ix() + 2U)] & 0xFFF_FFFFUL).to_uint() !=
    self.modules.dispatcher {
    return none
  }
  let ns = self.hidden(f, 2U)
  if self.class_of(ns) != CLASS_MODULE {
    return none
  }
  let id = self.hidden(ns, 0U).ix()
  let rec = self.modules.entries[u32i(id)]
  if rec.deferred == ns {
    return none
  }
  match rec.exports.get(self.hidden(f, 3U).bits) {
    None => none
    Some(slot) => {
      if slot.target == NIL || slot.key.bits < 2UL {
        return none
      }
      (self.modules.entries[u32i(slot.target)].env.ix(), slot.key)
    }
  }
}

///|
fn Runtime::make_namespace(self : Runtime, id : UInt32) -> Unit raise Throw {
  let seen : Set[UInt32] = Set([])
  let names : Set[UInt64] = Set([])
  self.collect_exports(id, seen, names, 0U)
  let name_bits : Array[UInt64] = []
  names.each(fn(b) { name_bits.push(b) })
  let keys : Array[Key] = []
  for i = 0; i < name_bits.length(); i = i + 1 {
    if keys.length() % 256 == 0 {
      self.poll()
    }
    let bits = name_bits[i]
    let key : Key = { bits, }
    let path : Set[ResolvePair] = Set([])
    match self.resolve_export(id, key, path, 0U) {
      Some(slot) =>
        if slot.target != NIL {
          self.modules.entries[u32i(id)].exports.set(bits, slot)
          keys.push(key)
        }
      None => ()
    }
  }
  keys.sort_by(fn(a, b) {
    let x = self.key_value(a)
    let y = self.key_value(b)
    self.str_cmp(x, y)
  })
  self.charge(keys.length().to_uint64() * 48UL)
  let target_names = self.modules.entries[u32i(id)].names
  target_names.clear()
  for i = 0; i < keys.length(); i = i + 1 {
    target_names.push(keys[i])
  }
}

///|
fn Runtime::module_get(
  self : Runtime,
  o : UInt32,
  key : Key,
) -> Desc? raise Throw {
  let id = self.hidden(Value::object(o), 0U).ix()
  let obj = Value::object(o)
  if self.modules.entries[u32i(id)].deferred == obj {
    if key == sym_at_to_string_tag {
      return Some(Desc::data(self.str("Deferred Module"), 0U))
    }
    if key.is_symbol() || key == sym_then {
      return None
    }
    self.demand_namespace(o)
  } else if key == sym_at_to_string_tag {
    return Some(Desc::data(self.str("Module"), 0U))
  }
  let slot = match self.modules.entries[u32i(id)].exports.get(key.bits) {
    Some(s) => s
    None => return None
  }
  let value = if slot.key.bits == 0UL {
    self.modules.entries[u32i(slot.target)].ns
  } else if slot.key.bits == 1UL {
    self.deferred_namespace(slot.target)
  } else {
    self.get(self.modules.entries[u32i(slot.target)].env, slot.key)
  }
  if value.is_empty() {
    raise self.reference_error("Uninitialized module binding")
  }
  Some(Desc::data(value, ENUMERABLE | WRITABLE))
}

///|
fn Runtime::module_has(
  self : Runtime,
  o : UInt32,
  key : Key,
) -> Bool raise Throw {
  if !key.is_symbol() && key != sym_then {
    self.demand_namespace(o)
  }
  let id = self.hidden(Value::object(o), 0U).ix()
  if key == sym_then &&
    self.modules.entries[u32i(id)].deferred == Value::object(o) {
    return false
  }
  key == sym_at_to_string_tag ||
  self.modules.entries[u32i(id)].exports.contains(key.bits)
}

///|
fn Runtime::module_keys(self : Runtime, o : UInt32) -> Array[Key] raise Throw {
  self.demand_namespace(o)
  let id = self.hidden(Value::object(o), 0U).ix()
  let names = self.modules.entries[u32i(id)].names
  let out : Array[Key] = Array(capacity=names.length() + 1)
  for i = 0; i < names.length(); i = i + 1 {
    out.push(names[i])
  }
  out.push(sym_at_to_string_tag)
  out
}

///|
fn Runtime::module_meta(self : Runtime, unit : UInt32) -> Value raise Throw {
  match self.modules.by_unit.get(unit) {
    Some(id) => self.modules.entries[u32i(id)].meta
    None => raise self.syntax_error("Not in module")
  }
}

///|
/// Initialize or reset a non-JSON module's local bindings (var/function to
/// undefined, let/const to TDZ empty, hoisted functions to fresh closures)
/// without disturbing already-linked import accessors.
fn Runtime::reset_module_bindings(self : Runtime, id : UInt32) -> Unit {
  let u = self.modules.entries[u32i(id)].unit
  let env = self.modules.entries[u32i(id)].env
  if !env.is_object() {
    return
  }
  let scope = self.units[u32i(u)].tree.scopes[0]
  let bindings = self.units[u32i(u)].tree.list(scope.bindings)
  for i = 0; i < bindings.length(); i = i + 1 {
    let bind = self.units[u32i(u)].tree.bindings[u32i(bindings[i])]
    if bind.kind == @parse.BindKind::Import {
      continue
    }
    let key = self.unit_key(u, bind.name)
    let value = if bind.kind == @parse.BindKind::Var ||
      bind.kind == @parse.BindKind::Function {
      val_undefined
    } else {
      val_empty
    }
    let flags = if bind.kind == @parse.BindKind::Const {
      CONFIGURABLE
    } else {
      HIDDEN
    }
    self.define_flags(env, key, value, flags)
  }
  let hoisted = self.units[u32i(u)].tree.list(scope.hoisted)
  for i = 0; i < hoisted.length(); i = i + 1 {
    let node = self.units[u32i(u)].tree.nodes[u32i(hoisted[i])]
    let name = self.units[u32i(u)].tree.refs[u32i(node.b)].name
    let key = self.unit_key(u, name)
    let f = self.closure(self.units[u32i(u)].first + node.a, env)
    if self.units[u32i(u)].tree.funcs[u32i(node.a)].name == NIL {
      self.set_hidden(f, 4U, { bits: sym_default.bits })
    }
    self.define_flags(env, key, f, HIDDEN)
  }
}

///|
fn Runtime::instantiate(self : Runtime, id : UInt32) -> Unit raise Throw {
  let u = self.modules.entries[u32i(id)].unit
  let env = self.modules.entries[u32i(id)].env
  self.reset_module_bindings(id)
  let exports_len = self.units[u32i(u)].tree.exports.length()
  for i = 0; i < exports_len; i = i + 1 {
    let e = self.units[u32i(u)].tree.exports[i]
    if e.module_idx != NIL &&
      !e.whole &&
      !self.modules.entries[u32i(id)].exports.contains(
        self.unit_key(u, e.name).bits,
      ) {
      raise self.syntax_error("Unresolved re-export")
    }
  }
  let imports_len = self.units[u32i(u)].tree.imports.length()
  for i = 0; i < imports_len; i = i + 1 {
    let imp = self.units[u32i(u)].tree.imports[i]
    let dep = self.modules.entries[u32i(id)].deps[u32i(imp.module_idx)]
    let local_name = self.units[u32i(u)].tree.bindings[u32i(imp.binding)].name
    let local_key = self.unit_key(u, local_name)
    let ns = if self.units[u32i(u)].tree.requests[u32i(imp.module_idx)].phase ==
      @parse.F_DEFER {
      self.deferred_namespace(dep)
    } else {
      self.modules.entries[u32i(dep)].ns
    }
    if imp.whole {
      self.define_flags(env, local_key, ns, 0U)
      continue
    }
    let key = self.unit_key(u, imp.name)
    if !self.modules.entries[u32i(dep)].exports.contains(key.bits) {
      let text = self.key_text(key)
      let from = self.units[u32i(u)].tree.str_to_string(
        self.units[u32i(u)].tree.requests[u32i(imp.module_idx)].specifier,
      )
      raise self.syntax_error(
        "The requested module '\{from}' does not provide an export named '\{text}'",
      )
    }
    let getter = self.new_native_with(self.modules.dispatcher, 0U, "", 0U, [
      ns,
      { bits: key.bits },
    ])
    let _ = self.ordinary_define(
      env.ix(),
      local_key,
      Desc::accessor(getter, val_undefined, 0U),
    )
  }
}

///|
fn module_dispatch(
  rt : Runtime,
  id : UInt32,
  base : UInt32,
  argc : UInt32,
) -> Bool {
  let a : Args = { base, argc }
  let f = rt.callee(a)
  let obj = rt.hidden(f, 2U)
  rt.ret = val_undefined
  if id == 0U {
    let key : Key = { bits: rt.hidden(f, 3U).bits }
    let result = try {
      rt.get(obj, key)
    } catch {
      Throw(v) => return rt.threw(v)
    }
    rt.ret = result
  } else if id == 1U || id == 2U {
    let mod_id = obj.ix()
    let expected_gen = rt.hidden(f, 3U).bits
    let rec = rt.modules.entries[u32i(mod_id)]
    let p = rec.promise
    if p.is_undefined() || rec.eval_gen != expected_gen {
      return true
    }
    if id == 2U {
      rt.reject(p, rt.arg(a, 0U))
    } else if rt.hidden(p, 0U).bits == 0UL {
      rec.pending = rec.pending - 1U
      if rec.pending == 0U {
        try {
          rt.execute_module(mod_id)
        } catch {
          Throw(v) => return rt.threw(v)
        }
      }
    }
    rt.ret = val_undefined
  } else if id == 3U {
    let url = rt.to_mbt_string(rt.hidden(f, 3U))
    let json = rt.hidden(f, 4U) == val_true
    let phase = rt.hidden(f, 5U).ix()
    try {
      rt.fulfill_import(obj, url, json, phase)
    } catch {
      Throw(v) => {
        if rt.terminated {
          rt.abandon_promise(obj, v)
          return rt.threw(v)
        }
        rt.reject(obj, v)
      }
    }
    rt.ret = val_undefined
  } else if id == 6U {
    let left = rt.hidden(f, 4U).bits - 1UL
    rt.set_hidden(f, 4U, Value::raw(left))
    if left == 0UL {
      rt.resolve(obj, rt.hidden(f, 3U))
    }
    rt.ret = val_undefined
  } else if id == 7U {
    rt.reject(obj, rt.arg(a, 0U))
    rt.ret = val_undefined
  } else if id == 5U {
    let arg = rt.arg(a, 0U)
    let name = try {
      rt.to_text(arg)
    } catch {
      Throw(v) => return rt.threw(v)
    }
    match rt.resolve_import(obj.ix(), name) {
      Some(url) => rt.ret = rt.str(url)
      None => {
        let err = rt.new_error(P_TYPE_ERROR, "Cannot resolve \{name}")
        return rt.threw(err)
      }
    }
  } else {
    rt.ret = obj
  }
  true
}

///|
fn Runtime::abandon_promise(self : Runtime, p : Value, reason : Value) -> Unit {
  if self.class_of(p) == CLASS_PROMISE && self.hidden(p, 0U).bits == 0UL {
    let rcnt = self.hidden(p, 6U).bits.to_int()
    if rcnt > 0 {
      self.pending_reactions = if rcnt >= self.pending_reactions {
        0
      } else {
        self.pending_reactions - rcnt
      }
      self.set_hidden(p, 6U, Value::raw(0UL))
    }
    self.set_hidden(p, 2U, val_undefined)
    self.set_hidden(p, 3U, val_undefined)
    self.reject(p, reason)
    self.mark_promise_handled(p)
  }
}

///|
fn Runtime::module_promise(self : Runtime, id : UInt32) -> Value raise Throw {
  let rec = self.modules.entries[u32i(id)]
  if rec.promise.is_undefined() {
    rec.promise = self.new_promise_checked()
  }
  rec.promise
}

///|
fn Runtime::rollback_module_record(
  self : Runtime,
  id : UInt32,
  force_settled : Bool,
) -> Unit {
  let rec = self.modules.entries[u32i(id)]
  let unsettled = !rec.promise.is_undefined() &&
    self.hidden(rec.promise, 0U).bits == 0UL
  if rec.started && (force_settled || unsettled || rec.visiting) {
    if unsettled {
      self.abandon_promise(rec.promise, val_undefined)
    }
    if !rec.async_promise.is_undefined() {
      self.abandon_promise(rec.async_promise, val_undefined)
      rec.async_promise = val_undefined
    }
    rec.promise = val_undefined
    rec.started = false
    rec.visiting = false
    rec.pending = 0U
    rec.ancestor = NIL
    rec.cycle_root = NIL
    rec.eval_gen = rec.eval_gen + 1UL
    if !rec.json {
      self.reset_module_bindings(id)
    }
  }
}

///|
/// Roll back any started-but-unsettled module records (including entire
/// strongly connected components containing an unsettled root) when a turn
/// terminates or aborts so subsequent retries re-evaluate cleanly with fresh
/// bindings and generation-isolated continuations/reactions.
///|
/// Cancel all pending dynamic `import()` promises during explicit teardown.
pub fn Runtime::cancel_dynamic_imports(
  self : Runtime,
  message : String,
) -> Int {
  if self.modules.pending_imports.is_empty() {
    return 0
  }
  let safe = self.check_host_error_message(message)
  let err = self.new_error_no_stack(P_ERROR, safe)
  let pending : Array[PendingImport] = []
  self.modules.pending_imports.each(fn(_tok, pi) { pending.push(pi) })
  self.modules.pending_imports.clear()
  for i = 0; i < pending.length(); i = i + 1 {
    self.abandon_promise(pending[i].promise, err)
  }
  pending.length()
}

///|
fn Runtime::rollback_terminated_modules(self : Runtime) -> Unit {
  let bad : Set[UInt32] = Set([])
  for i = 0; i < self.modules.entries.length(); i = i + 1 {
    let rec = self.modules.entries[i]
    let unsettled = !rec.promise.is_undefined() &&
      self.hidden(rec.promise, 0U).bits == 0UL
    if rec.started && (unsettled || rec.visiting) {
      let id = i2u32(i)
      bad.insert(id)
      if rec.cycle_root != NIL {
        bad.insert(rec.cycle_root)
      }
    }
  }
  if bad.is_empty() {
    return
  }
  for i = 0; i < self.modules.entries.length(); i = i + 1 {
    let rec = self.modules.entries[i]
    if rec.started && rec.cycle_root != NIL && bad.contains(rec.cycle_root) {
      bad.insert(i2u32(i))
    }
  }
  for i = 0; i < self.modules.entries.length(); i = i + 1 {
    let id = i2u32(i)
    if bad.contains(id) {
      self.rollback_module_record(id, true)
    }
  }
}

///|
fn Runtime::execute_module(self : Runtime, id : UInt32) -> Unit raise Throw {
  let rec = self.modules.entries[u32i(id)]
  let p = self.module_promise(id)
  let unit = rec.unit
  if !rec.json {
    if self.units[u32i(unit)].tree.has_top_await {
      self.check_pending_promises()
    }
    let f = self.closure(self.units[u32i(unit)].first, rec.env)
    let result = try {
      self.call_open(f, val_undefined, [])
    } catch {
      Throw(v) => {
        if self.terminated {
          raise Throw(v)
        }
        self.reject(p, v)
        return
      }
    }
    if self.units[u32i(unit)].tree.has_top_await {
      rec.async_promise = result
      self.react(result, val_undefined, val_undefined, p)
      return
    }
  }
  self.resolve(p, val_undefined)
}

///|
// One evaluation per record. The DFS stack identifies strongly connected
// components. Back edges never block, but a later import of any member
// waits on the component root (including its recorded evaluation error).
fn Runtime::evaluate_graph(self : Runtime, id : UInt32) -> Value raise Throw {
  let stack : Array[UInt32] = []
  try {
    self.visit_module(id, stack, 0U)
    self.poll()
  } catch {
    Throw(v) => {
      for i = 0; i < stack.length(); i = i + 1 {
        self.rollback_module_record(stack[i], true)
      }
      if self.terminated {
        self.rollback_terminated_modules()
      }
      raise Throw(v)
    }
  }
  let root = self.modules.entries[u32i(id)].cycle_root
  self.module_promise(if root == NIL { id } else { root })
}

///|
fn Runtime::visit_module(
  self : Runtime,
  id : UInt32,
  stack : Array[UInt32],
  depth : UInt32,
) -> Unit raise Throw {
  if self.modules.entries[u32i(id)].started {
    return
  }
  if depth > 192U {
    raise self.range_error("Module graph limit")
  }
  self.poll()
  let p = self.module_promise(id)
  self.modules.entries[u32i(id)].eval_gen = self.modules.entries[u32i(id)].eval_gen +
    1UL
  self.modules.entries[u32i(id)].started = true
  self.modules.entries[u32i(id)].visiting = true
  let index = i2u32(stack.length())
  self.modules.entries[u32i(id)].ancestor = index
  stack.push(id)
  let deps : Array[UInt32] = []
  let seen : Set[UInt32] = Set([])
  let unit = self.modules.entries[u32i(id)].unit
  let dep_count = self.modules.entries[u32i(id)].deps.length()
  for i = 0; i < dep_count; i = i + 1 {
    let dep = self.modules.entries[u32i(id)].deps[i]
    if self.units[u32i(unit)].tree.requests[i].phase == @parse.F_DEFER {
      self.async_deps(dep, deps, seen, 0U)
    } else {
      deps.push(dep)
    }
  }
  for i = 0; i < deps.length(); i = i + 1 {
    let dep = deps[i]
    self.visit_module(dep, stack, depth + 1U)
    let root = self.modules.entries[u32i(dep)].cycle_root
    if root == NIL {
      let a = self.modules.entries[u32i(id)].ancestor
      let b = self.modules.entries[u32i(dep)].ancestor
      self.modules.entries[u32i(id)].ancestor = if a < b { a } else { b }
      if self.modules.entries[u32i(dep)].visiting {
        continue
      }
    }
    let q = self.module_promise(if root == NIL { dep } else { root })
    let state = self.hidden(q, 0U).bits
    if state == 2UL {
      let reason = self.hidden(q, 1U)
      let handled = self.new_native_with(self.modules.dispatcher, 4U, "", 1U, [
        val_undefined,
      ])
      let _ = self.then(q, val_undefined, handled)
      self.reject(p, reason)
      break
    }
    if state == 0UL {
      self.modules.entries[u32i(id)].pending = self.modules.entries[u32i(id)].pending +
        1U
      let key = Value::raw(id.to_uint64())
      let gen = Value::raw(self.modules.entries[u32i(id)].eval_gen)
      let yes = self.new_native_with(self.modules.dispatcher, 1U, "", 0U, [
        key, gen,
      ])
      let no = self.new_native_with(self.modules.dispatcher, 2U, "", 1U, [
        key, gen,
      ])
      let _ = self.then(q, yes, no)
    }
  }
  if self.modules.entries[u32i(id)].pending == 0U &&
    self.hidden(p, 0U).bits == 0UL {
    self.execute_module(id)
  }
  self.modules.entries[u32i(id)].visiting = false
  if self.modules.entries[u32i(id)].ancestor == index {
    let start = u32i(index)
    for i = start; i < stack.length(); i = i + 1 {
      self.modules.entries[u32i(stack[i])].cycle_root = id
    }
    stack.truncate(start)
  }
}

///|
fn Runtime::dynamic_import(
  self : Runtime,
  unit : UInt32,
  spec : Value,
  opts : Value,
  flags : UInt32,
) -> Value raise Throw {
  let p = self.new_promise_checked()
  self.no_gc = self.no_gc + 1U
  try {
    self.schedule_import(unit, spec, opts, flags, p)
  } catch {
    Throw(v) => {
      self.no_gc = self.no_gc - 1U
      if self.terminated {
        self.abandon_promise(p, v)
        raise Throw(v)
      }
      self.reject(p, v)
      return p
    }
  }
  self.no_gc = self.no_gc - 1U
  p
}

///|
fn Runtime::schedule_import(
  self : Runtime,
  unit : UInt32,
  x : Value,
  options : Value,
  phase : UInt32,
  p : Value,
) -> Unit raise Throw {
  let name = self.to_text(x)
  let mut json = false
  let mut data : UInt32 = 0U
  if !options.is_undefined() {
    if !options.is_object() {
      raise self.type_error("Invalid import options")
    }
    let attrs = self.get_str(options, "with")
    if !attrs.is_undefined() {
      if !attrs.is_object() {
        raise self.type_error("Invalid import attributes")
      }
      let mut valid = true
      let keys = self.own_keys(attrs.ix())
      for i = 0; i < keys.length(); i = i + 1 {
        let key = keys[i]
        if key.is_symbol() {
          continue
        }
        match self.get_own(attrs.ix(), key) {
          Some(d) =>
            if (d.flags & ENUMERABLE) != 0U {
              let v = self.get(attrs, key)
              if !v.is_string() {
                raise self.type_error("Expected string import attribute")
              }
              let tv = self.to_mbt_string(v)
              if key == sym_type && tv == "json" {
                json = true
              } else if key == sym_type && tv == "text" {
                data = 1U
              } else if key == sym_type && tv == "bytes" {
                data = 2U
              } else {
                valid = false
              }
            }
          None => ()
        }
      }
      if !valid {
        raise self.type_error("Unsupported import attribute")
      }
    }
  }
  let referrer = match self.modules.referrers.get(unit) {
    Some(r) => r
    None => unit
  }
  if phase == @parse.F_SOURCE.to_uint() {
    let source = self.resolve_source_module(referrer, name)
    self.resolve(p, source)
    return
  }
  let url = match self.resolve_import(referrer, name) {
    Some(u) => u
    None =>
      raise self.type_error("Failed to resolve module specifier '\{name}'")
  }
  if self.modules.dispatcher == NIL {
    let m = self.add_mod({ f: module_dispatch })
    self.modules.dispatcher = m
  }
  let combined = phase | data
  let cache_key = if (combined & 3U) == 2U {
    "\{self.realm}:bytes:\{url}"
  } else if (combined & 3U) == 1U {
    "\{self.realm}:text:\{url}"
  } else {
    module_key(self.realm, url, json)
  }
  if !self.modules.ids.contains(cache_key) {
    match self.modules.import_loader {
      Some(loader) => {
        let token = self.modules.next_import_token
        self.modules.next_import_token = token + 1
        self.modules.pending_imports.set(token, {
          promise: p,
          url,
          json,
          phase: combined,
          realm: self.realm,
        })
        if loader(token, url, json) {
          return
        }
        self.modules.pending_imports.remove(token)
      }
      None => ()
    }
  }
  let address = self.str(url)
  let job = self.new_native_with(self.modules.dispatcher, 3U, "", 0U, [
    p,
    address,
    Value::bool(json),
    Value::raw(combined.to_uint64()),
  ])
  self.check_job_capacity(1)
  self.jobs.push({
    kind: JOB_CALL,
    a: job,
    b: val_undefined,
    c: val_undefined,
    d: val_undefined,
    realm: self.realm,
  })
}

///|
fn Runtime::fulfill_import(
  self : Runtime,
  p : Value,
  url : String,
  json : Bool,
  phase : UInt32,
) -> Unit raise Throw {
  let id = if (phase & 3U) != 0U {
    self.data_module(url, (phase & 3U) == 2U)
  } else {
    self.load_graph(url, json, None, false)
  }
  if (phase & @parse.F_DEFER.to_uint()) != 0U {
    let ns = self.deferred_namespace(id)
    let deps : Array[UInt32] = []
    let seen : Set[UInt32] = Set([])
    self.async_deps(id, deps, seen, 0U)
    if deps.is_empty() {
      self.resolve(p, ns)
      return
    }
    let ok = self.new_native_with(self.modules.dispatcher, 6U, "", 0U, [
      p,
      ns,
      Value::raw(deps.length().to_uint64()),
    ])
    let err = self.new_native_with(self.modules.dispatcher, 7U, "", 1U, [p])
    for i = 0; i < deps.length(); i = i + 1 {
      let evaluation = self.evaluate_graph(deps[i])
      let _ = self.then(evaluation, ok, err)
    }
    return
  }
  let evaluation = self.evaluate_graph(id)
  let ns = self.modules.entries[u32i(id)].ns
  let provide_ns = self.new_native_with(self.modules.dispatcher, 4U, "", 0U, [
    ns,
  ])
  self.react(evaluation, provide_ns, val_undefined, p)
}

///|
fn Runtime::data_module(
  self : Runtime,
  url : String,
  binary : Bool,
) -> UInt32 raise Throw {
  let key = if binary {
    "\{self.realm}:bytes:\{url}"
  } else {
    "\{self.realm}:text:\{url}"
  }
  match self.modules.ids.get(key) {
    Some(id) => return id
    None => ()
  }
  if self.modules.entries.length() >= 8192 {
    raise self.range_error("Module graph limit")
  }
  let value = if binary {
    let data = match self.modules.binary.get(url) {
      Some(d) => d
      None => raise self.type_error("Missing binary module")
    }
    let len = data.length().to_uint64()
    let buf = self.new_buffer(
      self.proto(P_ARRAY_BUFFER),
      len,
      val_undefined,
      false,
    )
    let bi = self.hidden(buf, 0U).as_int()
    for i = 0; i < data.length(); i = i + 1 {
      self.buffers[bi][i] = data[i]
    }
    self.set_hidden(buf, 3U, val_true)
    self.new_view(
      self.proto(P_INT8_ARRAY + 1U),
      buf,
      0UL,
      Value::uint(len),
      1U,
      false,
    )
  } else {
    let text = self.module_source(url, false)
    self.str(text)
  }
  let id = self.parse_module("", url, false, None, Some(value))
  self.make_namespace(id)
  self.modules.entries[u32i(id)].linked = true
  self.modules.ids.set(key, id)
  id
}

///|
fn Runtime::deferred_namespace(self : Runtime, id : UInt32) -> Value {
  if self.modules.entries[u32i(id)].deferred.is_undefined() {
    let ns = self.new_object_with(val_null, CLASS_MODULE, 1U)
    self.set_hidden(ns, 0U, Value::raw(id.to_uint64()))
    self.stop_extending(ns.ix())
    self.consts.push(ns)
    self.modules.entries[u32i(id)].deferred = ns
  }
  self.modules.entries[u32i(id)].deferred
}

///|
// Flatten only paths through synchronous modules. A TLA node evaluates
// its own dependencies in the ordinary DFS, preserving source order.
fn Runtime::async_deps(
  self : Runtime,
  id : UInt32,
  out : Array[UInt32],
  seen : Set[UInt32],
  depth : UInt32,
) -> Unit raise Throw {
  if seen.contains(id) {
    return
  }
  seen.insert(id)
  if depth > 192U {
    raise self.range_error("Module graph limit")
  }
  let unit = self.modules.entries[u32i(id)].unit
  if self.units[u32i(unit)].tree.has_top_await {
    out.push(id)
    return
  }
  let deps_len = self.modules.entries[u32i(id)].deps.length()
  for i = 0; i < deps_len; i = i + 1 {
    self.async_deps(
      self.modules.entries[u32i(id)].deps[i],
      out,
      seen,
      depth + 1U,
    )
  }
}

///|
fn Runtime::ready_sync(
  self : Runtime,
  id : UInt32,
  seen : Set[UInt32],
  depth : UInt32,
) -> Bool {
  if seen.contains(id) {
    return true
  }
  seen.insert(id)
  if depth > 192U {
    return false
  }
  let rec = self.modules.entries[u32i(id)]
  if rec.started {
    return !rec.promise.is_undefined() && self.hidden(rec.promise, 0U).bits != 0UL
  }
  if self.units[u32i(rec.unit)].tree.has_top_await {
    return false
  }
  for i = 0; i < rec.deps.length(); i = i + 1 {
    if !self.ready_sync(rec.deps[i], seen, depth + 1U) {
      return false
    }
  }
  true
}

///|
fn Runtime::demand_namespace(self : Runtime, o : UInt32) -> Unit raise Throw {
  let id = self.hidden(Value::object(o), 0U).ix()
  if self.modules.entries[u32i(id)].deferred != Value::object(o) {
    return
  }
  let seen : Set[UInt32] = Set([])
  if !self.ready_sync(id, seen, 0U) {
    raise self.type_error("Module is not ready for synchronous evaluation")
  }
  let p = self.evaluate_graph(id)
  if self.hidden(p, 0U).bits == 2UL {
    self.mark_promise_handled(p)
    raise Throw(self.hidden(p, 1U))
  }
}
