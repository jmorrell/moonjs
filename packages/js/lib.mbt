// Core entrypoint helpers for `jmorrell/moonjs`.

///|
pub fn is_identifier_start(cp : UInt32) -> Bool {
  cp == 0x24U || cp == 0x5FU || @unorm.id_start(cp)
}
