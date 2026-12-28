// Unicode character properties.
// Ported from .upstream/blood-browser/pkg/unorm/properties.blood.

///|
/// Unicode ID_Start, without ECMAScript's extra '$' and '_'.
pub fn id_start(c : UInt32) -> Bool {
  (flags_of(c) & 1) != 0
}

///|
/// Unicode ID_Continue, without ECMAScript's extra '$' and U+200C/U+200D.
pub fn id_continue(c : UInt32) -> Bool {
  (flags_of(c) & 2) != 0
}

///|
pub fn is_cased(c : UInt32) -> Bool {
  (flags_of(c) & 4) != 0
}

///|
pub fn is_letter_or_number(c : UInt32) -> Bool {
  (flags_of(c) & 32) != 0
}

///|
pub fn combining_class(c : UInt32) -> Byte {
  (norm_rec[norm_of(c)] >> 8).to_byte()
}
