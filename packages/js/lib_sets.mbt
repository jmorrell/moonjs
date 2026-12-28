// ES2025 Set methods (union, intersection, difference, symmetricDifference,
// isSubsetOf, isSupersetOf, isDisjointFrom) and Map.groupBy / Object.groupBy.
// Ported from .upstream/blood-browser/pkg/engine/js/lib_sets.blood.

///|
const SET_UNION : UInt32 = 15U

///|
const SET_INTERSECTION : UInt32 = 16U

///|
const SET_DIFFERENCE : UInt32 = 17U

///|
const SET_SYMMETRIC : UInt32 = 18U

///|
const SET_SUB : UInt32 = 19U

///|
const SET_SUPER : UInt32 = 20U

///|
const SET_DISJOINT : UInt32 = 21U

///|
fn Runtime::install_set_ops(self : Runtime, m : UInt32) -> Unit {
  self.install(self.proto(P_SET), m, [
    def_method("union", 32U + SET_UNION, len=1U),
    def_method("intersection", 32U + SET_INTERSECTION, len=1U),
    def_method("difference", 32U + SET_DIFFERENCE, len=1U),
    def_method("symmetricDifference", 32U + SET_SYMMETRIC, len=1U),
    def_method("isSubsetOf", 32U + SET_SUB, len=1U),
    def_method("isSupersetOf", 32U + SET_SUPER, len=1U),
    def_method("isDisjointFrom", 32U + SET_DISJOINT, len=1U),
  ])
}

///|
fn Runtime::direct_iterator(self : Runtime, v : Value) -> Iter raise Throw {
  if !v.is_object() {
    raise self.type_error("Iterator must be an object")
  }
  { object: v, next: self.get(v, sym_next) }
}

///|
fn Runtime::set_op(
  self : Runtime,
  op : UInt32,
  o : Value,
  other : Value,
) -> Value raise Throw {
  if !other.is_object() {
    raise self.type_error("Expected a set-like object")
  }
  let raw = self.get(other, sym_size)
  let number = self.to_number(raw)
  if number.is_nan() {
    raise self.type_error("Invalid set size")
  }
  let size = @num.to_integer(number)
  if size < 0.0 {
    raise self.range_error("Negative set size")
  }
  let has = self.get(other, sym_has)
  if !self.is_callable(has) {
    raise self.type_error("Expected a has method")
  }
  let keys = self.get(other, sym_keys)
  if !self.is_callable(keys) {
    raise self.type_error("Expected a keys method")
  }
  let own = self.ordered_size(o).to_double()
  if (op == SET_SUB && own > size) || (op == SET_SUPER && own < size) {
    return val_false
  }
  let out = if op >= SET_SUB {
    val_true
  } else {
    self.ordered_new(self.proto(P_SET), CLASS_SET)
  }
  let walk_own = op == SET_SUB ||
    (
      own <= size &&
      op != SET_SUPER &&
      op != SET_UNION &&
      op != SET_SYMMETRIC
    )
  let mut it : Iter = { object: val_undefined, next: val_undefined }
  // union and symmetricDifference obtain the keys iterator before copying.
  if op == SET_UNION || op == SET_SYMMETRIC {
    let obj = self.call(keys, other, [])
    it = self.direct_iterator(obj)
  }
  if op == SET_UNION || op == SET_SYMMETRIC || op == SET_DIFFERENCE {
    let c = OrderedCursor::new()
    let mut copied = 0UL
    while true {
      let p = self.ordered_next(o, c)
      if p == 0U {
        break
      }
      let k = self.val(p)
      self.ordered_insert(out, k, k)
      copied = copied + 1UL
      if (copied & 255UL) == 0UL {
        self.poll_work(256UL)
      }
    }
    if (copied & 255UL) > 0UL {
      self.poll_work(copied & 255UL)
    }
  }
  if walk_own {
    let src = if op == SET_DIFFERENCE { out } else { o }
    let c = OrderedCursor::new()
    while true {
      let p = self.ordered_next(src, c)
      if p == 0U {
        break
      }
      let k = self.val(p)
      let result = self.call(has, other, [k])
      if self.truthy(result) {
        if op == SET_DISJOINT {
          return val_false
        }
        if op == SET_DIFFERENCE {
          self.ordered_remove(out, p)
        }
        if op == SET_INTERSECTION && self.ordered_find(out, k) == 0U {
          self.ordered_insert(out, k, k)
        }
      } else if op == SET_SUB {
        return val_false
      }
    }
    return out
  }
  if it.object.is_undefined() {
    let obj = self.call(keys, other, [])
    it = self.direct_iterator(obj)
  }
  while true {
    match self.step(it) {
      None => break
      Some(x) => {
        let k = collection_key(x)
        if op == SET_DISJOINT || op == SET_SUPER {
          if (self.ordered_find(o, k) != 0U) == (op == SET_DISJOINT) {
            self.close_iter(it)
            return val_false
          }
          continue
        }
        let at = self.ordered_find(out, k)
        if op == SET_DIFFERENCE ||
          (op == SET_SYMMETRIC && self.ordered_find(o, k) != 0U) {
          if at != 0U {
            self.ordered_remove(out, at)
          }
        } else if at == 0U &&
          (op != SET_INTERSECTION || self.ordered_find(o, k) != 0U) {
          self.ordered_insert(out, k, k)
        }
      }
    }
  }
  out
}

///|
fn Runtime::group_items(
  self : Runtime,
  items : Value,
  cb : Value,
  is_map : Bool,
) -> Value raise Throw {
  if items.is_nullish() || !self.is_callable(cb) {
    raise self.type_error("Expected iterable and callback")
  }
  let it = self.iterate(items)
  let out = if is_map {
    self.ordered_new(self.proto(P_MAP), CLASS_MAP)
  } else {
    self.new_object_with(val_null, CLASS_OBJECT, 0U)
  }
  let mut i = 0UL
  while true {
    match self.step(it) {
      None => break
      Some(x) => {
        {
          errdefer {
            self.close_after_throw(it)
          }
          if i >= 9007199254740991UL {
            raise self.type_error("Too many items")
          }
          let key = self.call(cb, val_undefined, [x, Value::uint(i)])
          let mut list = val_undefined
          if is_map {
            let k = collection_key(key)
            let p = self.ordered_find(out, k)
            if p == 0U {
              list = self.new_array([])
              self.ordered_insert(out, k, list)
            } else {
              list = self.val(p + 1U)
            }
          } else {
            let k = self.to_key(key)
            list = self.get(out, k)
            if list.is_undefined() {
              list = self.new_array([])
              self.define_prop(out, k, list)
            }
          }
          self.array_push_checked(list, x)
        }
        i = i + 1UL
      }
    }
  }
  out
}
