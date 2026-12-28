// Pre-interned hot property names and well-known symbols.
// Ported from .upstream/blood-browser/pkg/engine/js/sym.blood.

///|
let sym_length : Key = { bits: 0xFFFC_0000_0000_0000UL + 516UL }

///|
let sym_name : Key = { bits: 0xFFFC_0000_0000_0000UL + 518UL }

///|
let sym_prototype : Key = { bits: 0xFFFC_0000_0000_0000UL + 520UL }

///|
let sym_constructor : Key = { bits: 0xFFFC_0000_0000_0000UL + 522UL }

///|
let sym_to_string : Key = { bits: 0xFFFC_0000_0000_0000UL + 524UL }

///|
let sym_value_of : Key = { bits: 0xFFFC_0000_0000_0000UL + 526UL }

///|
let sym_message : Key = { bits: 0xFFFC_0000_0000_0000UL + 530UL }

///|
let sym_stack : Key = { bits: 0xFFFC_0000_0000_0000UL + 532UL }

///|
let sym_cause : Key = { bits: 0xFFFC_0000_0000_0000UL + 534UL }

///|
let sym_errors : Key = { bits: 0xFFFC_0000_0000_0000UL + 536UL }

///|
let sym_value : Key = { bits: 0xFFFC_0000_0000_0000UL + 538UL }

///|
let sym_done : Key = { bits: 0xFFFC_0000_0000_0000UL + 540UL }

///|
let sym_next : Key = { bits: 0xFFFC_0000_0000_0000UL + 542UL }

///|
let sym_return : Key = { bits: 0xFFFC_0000_0000_0000UL + 544UL }

///|
let sym_throw : Key = { bits: 0xFFFC_0000_0000_0000UL + 546UL }

///|
let sym_get : Key = { bits: 0xFFFC_0000_0000_0000UL + 548UL }

///|
let sym_set : Key = { bits: 0xFFFC_0000_0000_0000UL + 550UL }

///|
let sym_writable : Key = { bits: 0xFFFC_0000_0000_0000UL + 552UL }

///|
let sym_enumerable : Key = { bits: 0xFFFC_0000_0000_0000UL + 554UL }

///|
let sym_configurable : Key = { bits: 0xFFFC_0000_0000_0000UL + 556UL }

///|
let sym_then : Key = { bits: 0xFFFC_0000_0000_0000UL + 558UL }

///|
let sym_index : Key = { bits: 0xFFFC_0000_0000_0000UL + 560UL }

///|
let sym_input : Key = { bits: 0xFFFC_0000_0000_0000UL + 562UL }

///|
let sym_groups : Key = { bits: 0xFFFC_0000_0000_0000UL + 564UL }

///|
let sym_indices : Key = { bits: 0xFFFC_0000_0000_0000UL + 566UL }

///|
let sym_last_index : Key = { bits: 0xFFFC_0000_0000_0000UL + 568UL }

///|
let sym_source : Key = { bits: 0xFFFC_0000_0000_0000UL + 570UL }

///|
let sym_flags : Key = { bits: 0xFFFC_0000_0000_0000UL + 572UL }

///|
let sym_callee : Key = { bits: 0xFFFC_0000_0000_0000UL + 574UL }

///|
let sym_caller : Key = { bits: 0xFFFC_0000_0000_0000UL + 576UL }

///|
let sym_arguments : Key = { bits: 0xFFFC_0000_0000_0000UL + 578UL }

///|
let sym_apply : Key = { bits: 0xFFFC_0000_0000_0000UL + 580UL }

///|
let sym_has : Key = { bits: 0xFFFC_0000_0000_0000UL + 586UL }

///|
let sym_delete_property : Key = { bits: 0xFFFC_0000_0000_0000UL + 588UL }

///|
let sym_define_property : Key = { bits: 0xFFFC_0000_0000_0000UL + 590UL }

///|
let sym_get_own_property_descriptor : Key = {
  bits: 0xFFFC_0000_0000_0000UL + 592UL,
}

///|
let sym_own_keys : Key = { bits: 0xFFFC_0000_0000_0000UL + 594UL }

///|
let sym_get_prototype_of : Key = { bits: 0xFFFC_0000_0000_0000UL + 596UL }

///|
let sym_set_prototype_of : Key = { bits: 0xFFFC_0000_0000_0000UL + 598UL }

///|
let sym_is_extensible : Key = { bits: 0xFFFC_0000_0000_0000UL + 600UL }

///|
let sym_prevent_extensions : Key = { bits: 0xFFFC_0000_0000_0000UL + 602UL }

///|
let sym_construct : Key = { bits: 0xFFFC_0000_0000_0000UL + 604UL }

///|
let sym_proxy : Key = { bits: 0xFFFC_0000_0000_0000UL + 606UL }

///|
let sym_revoke : Key = { bits: 0xFFFC_0000_0000_0000UL + 608UL }

///|
let sym_raw : Key = { bits: 0xFFFC_0000_0000_0000UL + 610UL }

///|
let sym_default : Key = { bits: 0xFFFC_0000_0000_0000UL + 612UL }

///|
let sym_join : Key = { bits: 0xFFFC_0000_0000_0000UL + 614UL }

///|
let sym_exec : Key = { bits: 0xFFFC_0000_0000_0000UL + 618UL }

///|
let sym_global : Key = { bits: 0xFFFC_0000_0000_0000UL + 620UL }

///|
let sym_ignore_case : Key = { bits: 0xFFFC_0000_0000_0000UL + 622UL }

///|
let sym_multiline : Key = { bits: 0xFFFC_0000_0000_0000UL + 624UL }

///|
let sym_dot_all : Key = { bits: 0xFFFC_0000_0000_0000UL + 626UL }

///|
let sym_unicode : Key = { bits: 0xFFFC_0000_0000_0000UL + 628UL }

///|
let sym_unicode_sets : Key = { bits: 0xFFFC_0000_0000_0000UL + 630UL }

///|
let sym_sticky : Key = { bits: 0xFFFC_0000_0000_0000UL + 632UL }

///|
let sym_has_indices : Key = { bits: 0xFFFC_0000_0000_0000UL + 634UL }

///|
let sym_keys : Key = { bits: 0xFFFC_0000_0000_0000UL + 636UL }

///|
let sym_size : Key = { bits: 0xFFFC_0000_0000_0000UL + 638UL }

///|
let sym_add : Key = { bits: 0xFFFC_0000_0000_0000UL + 640UL }

///|
let sym_resolve : Key = { bits: 0xFFFC_0000_0000_0000UL + 642UL }

///|
let sym_reject : Key = { bits: 0xFFFC_0000_0000_0000UL + 644UL }

///|
let sym_promise : Key = { bits: 0xFFFC_0000_0000_0000UL + 646UL }

///|
let sym_status : Key = { bits: 0xFFFC_0000_0000_0000UL + 650UL }

///|
let sym_reason : Key = { bits: 0xFFFC_0000_0000_0000UL + 652UL }

///|
let sym_undefined : Key = { bits: 0xFFFC_0000_0000_0000UL + 658UL }

///|
let sym_null : Key = { bits: 0xFFFC_0000_0000_0000UL + 660UL }

///|
let sym_true : Key = { bits: 0xFFFC_0000_0000_0000UL + 662UL }

///|
let sym_false : Key = { bits: 0xFFFC_0000_0000_0000UL + 664UL }

///|
let sym_object : Key = { bits: 0xFFFC_0000_0000_0000UL + 666UL }

///|
let sym_function : Key = { bits: 0xFFFC_0000_0000_0000UL + 668UL }

///|
let sym_number : Key = { bits: 0xFFFC_0000_0000_0000UL + 670UL }

///|
let sym_string : Key = { bits: 0xFFFC_0000_0000_0000UL + 672UL }

///|
let sym_boolean : Key = { bits: 0xFFFC_0000_0000_0000UL + 674UL }

///|
let sym_symbol : Key = { bits: 0xFFFC_0000_0000_0000UL + 676UL }

///|
let sym_bigint : Key = { bits: 0xFFFC_0000_0000_0000UL + 678UL }

///|
let sym_nan : Key = { bits: 0xFFFC_0000_0000_0000UL + 680UL }

///|
let sym_infinity : Key = { bits: 0xFFFC_0000_0000_0000UL + 682UL }

///|
let sym_async : Key = { bits: 0xFFFC_0000_0000_0000UL + 690UL }

///|
let sym_suppressed : Key = { bits: 0xFFFC_0000_0000_0000UL + 698UL }

///|
let sym_error : Key = { bits: 0xFFFC_0000_0000_0000UL + 700UL }

///|
let sym_dispose : Key = { bits: 0xFFFC_0000_0000_0000UL + 702UL }

///|
let sym_dispose_async : Key = { bits: 0xFFFC_0000_0000_0000UL + 704UL }

///|
let sym_entries : Key = { bits: 0xFFFC_0000_0000_0000UL + 706UL }

///|
let sym_url : Key = { bits: 0xFFFC_0000_0000_0000UL + 716UL }

///|
let sym_type : Key = { bits: 0xFFFC_0000_0000_0000UL + 718UL }

///|
let sym_to_locale_string : Key = { bits: 0xFFFC_0000_0000_0000UL + 724UL }

///|
let sym_at_iterator : Key = { bits: 0xFFFD_0000_0000_0000UL + 748UL }

///|
let sym_at_async_iterator : Key = { bits: 0xFFFD_0000_0000_0000UL + 750UL }

///|
let sym_at_has_instance : Key = { bits: 0xFFFD_0000_0000_0000UL + 752UL }

///|
let sym_at_to_primitive : Key = { bits: 0xFFFD_0000_0000_0000UL + 754UL }

///|
let sym_at_to_string_tag : Key = { bits: 0xFFFD_0000_0000_0000UL + 756UL }

///|
let sym_at_species : Key = { bits: 0xFFFD_0000_0000_0000UL + 758UL }

///|
let sym_at_is_concat_spreadable : Key = {
  bits: 0xFFFD_0000_0000_0000UL + 760UL,
}

///|
let sym_at_unscopables : Key = { bits: 0xFFFD_0000_0000_0000UL + 762UL }

///|
let sym_at_match : Key = { bits: 0xFFFD_0000_0000_0000UL + 764UL }

///|
let sym_at_match_all : Key = { bits: 0xFFFD_0000_0000_0000UL + 766UL }

///|
let sym_at_replace : Key = { bits: 0xFFFD_0000_0000_0000UL + 768UL }

///|
let sym_at_search : Key = { bits: 0xFFFD_0000_0000_0000UL + 770UL }

///|
let sym_at_split : Key = { bits: 0xFFFD_0000_0000_0000UL + 772UL }

///|
let sym_at_dispose : Key = { bits: 0xFFFD_0000_0000_0000UL + 774UL }

///|
let sym_at_async_dispose : Key = { bits: 0xFFFD_0000_0000_0000UL + 776UL }

///|
const SYM_FIRST_SYMBOL : UInt32 = 748U

///|
let sym_names : ReadOnlyArray[String] = [
  "length", "name", "prototype", "constructor", "toString", "valueOf", "toJSON",
  "message", "stack", "cause", "errors", "value", "done", "next", "return", "throw",
  "get", "set", "writable", "enumerable", "configurable", "then", "index", "input",
  "groups", "indices", "lastIndex", "source", "flags", "callee", "caller", "arguments",
  "apply", "call", "bind", "has", "deleteProperty", "defineProperty", "getOwnPropertyDescriptor",
  "ownKeys", "getPrototypeOf", "setPrototypeOf", "isExtensible", "preventExtensions",
  "construct", "proxy", "revoke", "raw", "default", "join", "concat", "exec", "global",
  "ignoreCase", "multiline", "dotAll", "unicode", "unicodeSets", "sticky", "hasIndices",
  "keys", "size", "add", "resolve", "reject", "promise", "all", "status", "reason",
  "fulfilled", "rejected", "undefined", "null", "true", "false", "object", "function",
  "number", "string", "boolean", "symbol", "bigint", "NaN", "Infinity", "eval", "anonymous",
  "globalThis", "async", "column", "line", "fileName", "suppressed", "error", "dispose",
  "disposeAsync", "entries", "forEach", "map", "filter", "meta", "url", "type", "module",
  "__proto__", "toLocaleString", "buffer", "byteLength", "byteOffset", "species",
  "description", "hasOwnProperty", "isArray", "from", "of", "push", "slice",
]

///|
let sym_symbols : ReadOnlyArray[String] = [
  "iterator", "asyncIterator", "hasInstance", "toPrimitive", "toStringTag", "species",
  "isConcatSpreadable", "unscopables", "match", "matchAll", "replace", "search",
  "split", "dispose", "asyncDispose",
]
