// Whitebox tests for internal Unicode tables, case closure invariants, and helpers.

///|
test "regexp_data table lengths match upstream Unicode 17 tables" {
  assert_eq(data_gc.length(), 5106)
  assert_eq(data_script.length(), 3525)
  assert_eq(data_script_ext.length(), 1564)
  assert_eq(data_binary.length(), 4935)
  assert_eq(data_fold.length(), 767)
  assert_eq(data_upper.length(), 674)
  assert_eq(data_basic_emoji.length(), 173)
  assert_eq(data_basic_emoji_vs.length(), 249)
  assert_eq(data_modifier_base.length(), 90)
  assert_eq(data_flags.length(), 518)
  assert_eq(data_tags.length(), 15)
  assert_eq(data_zwj_alphabet.length(), 142)
  assert_eq(data_zwj.length(), 5048)
  assert_eq((0xFFFF_FFFF_FFFF_FFFFUL).popcnt(), 64)
  assert_eq(0UL.popcnt(), 0)
}

///|
test "case closure equals canonical preimage for mixed and already closed sets" {
  for unicode in [true, false] {
    let m = load_case_map(unicode)
    for pattern in 0..<6 {
      let s : Array[UInt32] = match pattern {
        0 => [0U, END]
        1 => [9U, 14U, 32U, 33U, 160U, 161U, 0x2028U, 0x202AU]
        2 => [65U, 91U, 0x17FU, 0x180U, 0x3C2U, 0x3C3U]
        3 => [0U, 0x212AU, 0x212BU, END]
        4 => [0x10400U, 0x10428U]
        _ => [0xB5U, 0xB6U, 0x3A3U, 0x3A4U, 0x1E9EU, 0x1E9FU]
      }
      let c = canon_set(m, s[:])
      let result = case_closure(m, s.copy())
      for i in 0..<m.from.length() {
        assert_eq(set_has(result[:], m.from[i]), set_has(c[:], m.to[i]))
        assert_eq(
          set_has(result[:], m.to[i]),
          set_has(c[:], canon(m.from[:], m.to[:], m.to[i])),
        )
      }
      assert_eq(case_closure(m, result.copy()), result)
    }
  }
}
