// The syntax tree the parser hands to the compiler.
// Ported from .upstream/blood-browser/pkg/engine/js/ast.blood.
//
// Nodes live in one flat array and name each other by UInt32 index.
// What `a`, `b`, `c` mean depends on `op`:
//   e  expression node        s  statement node       p  binding or assignment pattern node
//   L  list: `lists[x]` is a length and `lists[x+1..]` its items; `Program::list(x)` gives the items. List 0 is empty.
//   S  index into `strs`; `Program::str(x)` gives the WTF-8 bytes. Equal text always has an equal index.
//   F  index into `funcs`     R  index into `refs`    ?  may be `NIL`

///|
/// Deepest nesting of expressions, statements and functions the parser accepts.
pub const MAX_DEPTH : UInt32 = 1200U

///|
pub const NIL : UInt32 = 0xFFFF_FFFFU

///|
/// Zero bytes after the end of `Program.source`, which let the lexer read ahead without checks.
pub const PADDING : Int = 64

///|
/// Stands for the lists and nodes of a function whose syntax was let go (`settle`, `shed`), in its
/// `Func`, `Scope`s, `Class`es and `Member`s.
pub const GONE : UInt32 = 0xFFFF_FFFEU

///|
/// `Node.flags` of property-like and call-like nodes.
pub const F_COMPUTED : UInt16 = 1

///|
pub const F_METHOD : UInt16 = 2

///|
pub const F_GETTER : UInt16 = 4

///|
pub const F_SETTER : UInt16 = 8

///|
pub const F_SHORTHAND : UInt16 = 16

///|
pub const F_PROTO : UInt16 = 32

///|
pub const F_OPTIONAL : UInt16 = 64

///|
pub const F_PREFIX : UInt16 = 128

///|
pub const F_DEC : UInt16 = 256

///|
pub const F_EVAL : UInt16 = 512

///|
pub const F_AWAIT : UInt16 = 1024

///|
pub const F_STATIC : UInt16 = 2048

///|
pub const F_SOURCE : UInt16 = 4096

///|
pub const F_DEFER : UInt16 = 8192

///|
/// On `Ident`: written in parentheses, so `(x) = function () {}` gives the function no name.
pub const F_PARENED : UInt16 = 0x8000

///|
#derive(Eq, Debug)
pub(all) enum Op {
  // -- Expressions ------------------------------------------------------------------------
  /// a: index into `nums`
  Num
  /// a: S
  Str
  /// a: S, the digits without separators or `n`: decimal, or after `0x`, `0o` or `0b`
  BigInt
  /// a: S pattern, b: S flags
  Regex
  /// a: L of cooked S? (NIL for an invalid escape in a tagged template), b: L of raw S, c: L of e
  Template
  /// a: e tag, b: Template node
  Tagged
  /// a: S name, b: R
  Ident
  /// b: R of the `This` binding
  This
  /// Only as the object of `Member` or `Index`, and as `b` of `SuperCall`.
  /// a: R of `This`, b: R of `Callee`, c: R of `NewTarget`, or `NIL` outside `SuperCall`
  Super
  Null
  True
  False
  /// b: R of the `NewTarget` binding
  NewTarget
  ImportMeta
  /// a: L of e? (NIL is a hole; `Spread` allowed)
  Array
  /// a: L of Prop or Spread
  Object
  /// a: key (Str, Num, BigInt, or any e when F_COMPUTED), b: e value. Flags: F_COMPUTED, F_METHOD,
  /// F_GETTER, F_SETTER, F_SHORTHAND, F_PROTO (`__proto__: v`).
  Prop
  /// a: F. Accessors, methods and function expressions; an `Arrow` never has its own `this`
  Function
  Arrow
  /// a: index into `classes`
  Class
  /// a: e, flags: a `Unary` as u16
  Unary
  /// a: e target, flags: F_PREFIX, F_DEC
  Update
  /// a: e, b: e, flags: a `Binary` as u16
  Binary
  /// a: e, b: e
  And
  Or
  Coalesce
  /// a: p or e target, b: e. A pattern target only here
  Assign
  /// a: e target, b: e, flags: a `Binary` as u16
  AssignOp
  /// a: e target, b: e
  AssignAnd
  AssignOr
  AssignCoalesce
  /// a: e, b: e, c: e
  Cond
  /// a: e callee, b: L of e or Spread, flags: F_OPTIONAL. A direct `eval(...)` has F_EVAL
  Call
  /// a: e callee, b: L
  New
  /// a: L of arguments, b: Super node
  SuperCall
  /// a: e object, b: S name, flags: F_OPTIONAL
  Member
  /// a: e object, b: e key, flags: F_OPTIONAL
  Index
  /// a: e object, b: S name with its `#`, c: R of the private name, flags: F_OPTIONAL
  Private
  /// a: S name with its `#`, b: e object, c: R: `#x in obj`
  PrivateIn
  /// a: e. The whole of a chain with `?.`: a short-circuit inside it makes this `undefined`
  Chain
  /// a: L of e
  Seq
  /// a: e
  Spread
  /// a: e?
  Yield
  /// a: e
  YieldStar
  Await
  /// a: e, b: e? options, flags: import phase (as on Request)
  ImportCall
  /// Never made: parentheses leave no trace but F_PARENED and the shape of the tree.
  Paren

  // -- Patterns ---------------------------------------------------------------------------
  /// a: L of p?, `PatDefault` or `PatRest`
  PatArray
  /// a: L of PatProp or PatRest
  PatObject
  /// a: key as in Prop, b: p or PatDefault, flags: F_COMPUTED, F_SHORTHAND
  PatProp
  /// a: p, b: e
  PatDefault
  /// a: p
  PatRest

  // -- Statements -------------------------------------------------------------------------
  /// a: e
  ExprStmt
  /// a: L of Declarator, flags: a `DeclKind` as u16
  VarDecl
  /// a: p, b: e?
  Declarator
  /// a: F, b: R, c: R?.
  FunctionDecl
  /// a: index into `classes`, b: R
  ClassDecl
  /// a: e?
  Return
  /// a: e, b: s, c: s?
  If
  /// a: ForHead node, b: s, c: scope? of the `let`s, copied for each turn
  For
  /// a: VarDecl, e or NIL, b: e?, c: e?
  ForHead
  /// a: ForInHead, b: s, c: scope? of the `let`s, new for each turn.
  ForIn
  ForOf
  /// a: VarDecl with one Declarator, p or e, b: e
  ForInHead
  /// a: e, b: s
  While
  /// a: s, b: e
  DoWhile
  /// a: L of s, b: scope?
  Block
  /// a: S?
  Break
  Continue
  /// a: e
  Throw
  /// a: Block, b: Catch?, c: Block?
  Try
  /// a: p?, b: Block, c: scope? of the parameter
  Catch
  /// a: e, b: L of Case, c: scope?
  Switch
  /// a: e?, b: L of s
  Case
  /// a: S, b: s
  Labeled
  /// a: e, b: s, c: scope
  With
  Empty
  Debugger
  /// a: e, b: R of the binding `*default*`. `export default <expression>`.
  ExportDefault
}

///|
#derive(Eq, Debug)
pub(all) enum Unary {
  Neg
  Plus
  Not
  BitNot
  Typeof
  Void
  Delete
}

///|
#derive(Eq, Debug)
pub(all) enum Binary {
  Add
  Sub
  Mul
  Div
  Mod
  Exp
  Shl
  Shr
  UShr
  BitAnd
  BitOr
  BitXor
  Eq
  Ne
  StrictEq
  StrictNe
  Lt
  Le
  Gt
  Ge
  In
  InstanceOf
}

///|
#derive(Eq, Debug)
pub(all) enum DeclKind {
  Var
  Let
  Const
  Using
  AwaitUsing
}

///|
/// `pos` is where an error in the node belongs, a byte offset.
#derive(Eq, Debug)
pub(all) struct Node {
  mut op : Op
  mut flags : UInt16
  mut a : UInt32
  mut b : UInt32
  mut c : UInt32
  pos : UInt32
}

///|
#derive(Eq, Debug)
pub(all) enum BindKind {
  Var
  Let
  Const
  Class
  Function
  Param
  CatchParam
  Import
  FunctionName
  Arguments
  This
  PrivateName
  NewTarget
  Callee
}

///|
/// A declared name. `using` declares a `Const`. A function declared in a block is a `Function`.
#derive(Eq, Debug)
pub(all) struct Binding {
  name : UInt32
  mut kind : BindKind
  scope : UInt32
  /// Used from an inner function (or an `eval` or `with` could), so it lives in a heap scope.
  mut captured : Bool
  /// Some use may run before the declaration, so reads have to check for it.
  mut tdz : Bool
  /// Written after its declaration. For a `Var`, an initializer counts as such a write.
  mut assigned : Bool
  /// Its place among the captured bindings of its scope.
  mut slot : UInt32
}

///|
/// One use of a name.
#derive(Eq, Debug)
pub(all) struct Ref {
  name : UInt32
  /// Index into `bindings`. `NIL` for a global, or when `dynamic`.
  mut binding : UInt32
  mut scope : UInt32
  /// Under a `with` or a sloppy direct `eval`: look it up by name at run time.
  mut dynamic : Bool
  /// This use may run before the declaration. Never set on the declaration itself.
  mut tdz : Bool
  /// Declares or assigns the name (`x++` and `x += 1` do both).
  mut write : Bool
  /// The identifier in a declaration, not a use.
  mut decl : Bool
}

///|
#derive(Eq, Debug)
pub(all) enum ScopeKind {
  Script
  Module
  Function
  FunctionBody
  Block
  Catch
  Class
  With
  Eval
  For
  Switch
}

///|
#derive(Eq, Debug)
pub(all) struct Scope {
  kind : ScopeKind
  /// Some binding is captured, so entering makes a heap scope. Always true for `With`.
  mut heap : Bool
  /// A direct `eval` is in it, at any depth.
  mut has_eval : Bool
  /// It has a second binding of some name, so captured ones are looked up by name.
  mut by_name : Bool
  mut parent : UInt32
  mut func : UInt32
  /// L of indexes into `bindings`
  mut bindings : UInt32
  /// L of FunctionDecl nodes to initialize on entry, in source order: the last of a name wins.
  mut hoisted : UInt32
}

///|
pub fn Scope::copy(self : Scope) -> Scope {
  {
    kind: self.kind,
    heap: self.heap,
    has_eval: self.has_eval,
    by_name: self.by_name,
    parent: self.parent,
    func: self.func,
    bindings: self.bindings,
    hoisted: self.hoisted,
  }
}

///|
#derive(Eq, Debug)
pub(all) enum FuncKind {
  Normal
  Arrow
  Method
  Getter
  Setter
  ClassConstructor
  DerivedConstructor
  FieldInit
  StaticBlock
}

///|
#derive(Eq, Debug)
pub(all) struct Func {
  /// S? of the name it is written with.
  mut name : UInt32
  kind : FuncKind
  mut is_async : Bool
  mut is_generator : Bool
  mut strict : Bool
  /// A function expression, not a declaration.
  mut is_expr : Bool
  /// Every parameter is a plain name.
  mut simple_params : Bool
  /// `body` is one expression node: an arrow, or a FieldInit. Its value is the result.
  mut expr_body : Bool
  /// Of this function itself, or of an arrow in it that takes them from here.
  mut uses_this : Bool
  mut uses_arguments : Bool
  mut has_direct_eval : Bool
  /// L of patterns, `PatDefault` or `PatRest` nodes.
  mut params : UInt32
  /// `length`.
  mut arity : UInt32
  /// L of statements, or with `expr_body`, one expression node.
  mut body : UInt32
  mut scope : UInt32
  mut body_scope : UInt32
  mut parent : UInt32
  /// Source text, for `toString`.
  from : UInt32
  mut to : UInt32
}

///|
pub fn Func::copy(self : Func) -> Func {
  {
    name: self.name,
    kind: self.kind,
    is_async: self.is_async,
    is_generator: self.is_generator,
    strict: self.strict,
    is_expr: self.is_expr,
    simple_params: self.simple_params,
    expr_body: self.expr_body,
    uses_this: self.uses_this,
    uses_arguments: self.uses_arguments,
    has_direct_eval: self.has_direct_eval,
    params: self.params,
    arity: self.arity,
    body: self.body,
    scope: self.scope,
    body_scope: self.body_scope,
    parent: self.parent,
    from: self.from,
    to: self.to,
  }
}

///|
#derive(Eq, Debug)
pub(all) struct Class {
  /// S?
  mut name : UInt32
  /// e or `NIL`.
  mut heritage : UInt32
  /// Index into `funcs`, or `NIL` for the default constructor.
  ctor : UInt32
  /// `members[first_member .. first_member + member_count]`, in source order, without the constructor
  first_member : UInt32
  member_count : UInt32
  /// Holds the class's own name (kind `Class`) and the private names. Never `NIL`.
  scope : UInt32
  /// Index of the binding of its own name inside `scope`, or `NIL`.
  binding : UInt32
  from : UInt32
  to : UInt32
}

///|
/// `Accessor` is for the decorators proposal and never made.
#derive(Eq, Debug)
pub(all) enum MemberKind {
  Method
  Getter
  Setter
  Field
  StaticBlock
  Accessor
}

///|
#derive(Eq, Debug)
pub(all) struct Member {
  mut kind : MemberKind
  is_static : Bool
  mut computed : Bool
  mut private : Bool
  /// A key node as in `Prop`, or with `private`, a `strs` index with its `#`. `NIL` for a StaticBlock.
  mut key : UInt32
  /// Function of a method, accessor, field initializer or static block; `NIL` for a bare field.
  mut func : UInt32
  /// With `private`: index into `bindings` of the `PrivateName`. A getter and setter share one.
  mut binding : UInt32
}

///|
/// One request per distinct specifier, phase and set of attributes, in source order.
#derive(Eq, Debug)
pub(all) struct Request {
  /// 0 for ordinary imports, F_SOURCE for import source, F_DEFER for import defer.
  phase : UInt16
  /// S
  specifier : UInt32
  /// L of S pairs, key then value, of `with { type: "json" }`, sorted by key
  mut attributes : UInt32
}

///|
/// `import { name as binding } from module`. `whole` is `import * as binding`, with `name` `NIL`.
#derive(Eq, Debug)
pub(all) struct ImportEntry {
  mut module_idx : UInt32
  name : UInt32
  binding : UInt32
  whole : Bool
  pos : UInt32
}

///|
/// `module_idx` is an index into `requests`, or `NIL` for something of this module, which is then
/// `binding`, an index into `bindings` (`*default*` for a default export without a name).
#derive(Eq, Debug)
pub(all) struct ExportEntry {
  name : UInt32
  mut binding : UInt32
  mut module_idx : UInt32
  mut import_name : UInt32
  mut whole : Bool
  pos : UInt32
}

///|
/// Bytes `from..from + len` of the source, or of `extra` when the top bit of `from` is set.
#derive(Eq, Debug)
pub(all) struct StrRange {
  from : UInt32
  len : UInt32
}

///|
pub(all) struct Program {
  mut nodes : Array[Node]
  mut lists : Array[UInt32]
  mut nums : Array[Double]
  /// Cooked strings and names in WTF-8: a lone surrogate is encoded as three bytes. Read them
  /// with `Program::str`.
  mut strs : Array[StrRange]
  /// Text of the strings that aren't in the source as they are.
  mut extra : Array[Byte]
  mut funcs : Array[Func]
  mut classes : Array[Class]
  mut members : Array[Member]
  mut scopes : Array[Scope]
  mut bindings : Array[Binding]
  mut refs : Array[Ref]
  /// L of top-level statements. `funcs[0]` is the program itself and `scopes[0]` its scope.
  mut body : UInt32
  strict : Bool
  is_module : Bool
  strip_types : Bool
  has_top_await : Bool
  mut requests : Array[Request]
  mut imports : Array[ImportEntry]
  mut exports : Array[ExportEntry]
  /// UTF-8 / WTF-8 source, kept for `Function.prototype.toString` and error positions, followed by
  /// `PADDING` zero bytes. `Program::text` leaves those out.
  mut source : Array[Byte]
  /// For `reparse`: where each function is, the index of `strs`, and the refs with which functions
  /// in blocks are copied out of them (Annex B), by the ref of the declaration.
  mut spans : Array[Span]
  mut names : Names
  mut copies : Array[(UInt32, UInt32)]
  /// The code of a direct `eval` in a function: its `this` is that function's, found by name in the scopes
  /// around, also from an arrow function in here. `outer_kind` is what sort of function it is.
  mut in_function : Bool
  mut outer_kind : FuncKind
}

///|
/// Whether the syntax of the top level is there, as it must be to link the program.
pub fn Program::is_whole(self : Program) -> Bool {
  self.body != GONE
}

///|
/// The items of an L.
pub fn Program::list(self : Program, x : UInt32) -> ArrayView[UInt32] {
  let idx = x.reinterpret_as_int()
  let at = idx + 1
  let len = self.lists[idx].reinterpret_as_int()
  self.lists[at:at + len]
}

///|
/// The WTF-8 bytes of an S.
pub fn Program::str(self : Program, x : UInt32) -> ArrayView[Byte] {
  let r = self.strs[x.reinterpret_as_int()]
  let at = (r.from & 0x7FFF_FFFFU).reinterpret_as_int()
  let len = r.len.reinterpret_as_int()
  if r.from >= 0x8000_0000U {
    return self.extra[at:at + len]
  }
  self.source[at:at + len]
}

///|
/// The source without its padding.
pub fn Program::text(self : Program) -> ArrayView[Byte] {
  self.source[0:self.source.length() - PADDING]
}

///|
/// FunctionBody takes the text *inside* the braces. funcs[0] is the function
/// with an empty parameter list; return, new.target and arguments work here.
#derive(Eq, Debug)
pub(all) enum Goal {
  Script
  Module
  Eval
  FunctionBody
}

///|
/// `pos` is a byte offset.
pub suberror SyntaxError {
  SyntaxError(message~ : String, pos~ : UInt32)
}
