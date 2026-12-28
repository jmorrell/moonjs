///|
test "unidata table sizes and sorted-key invariants match upstream Unicode 17.0.0" {
  assert_eq(norm_1.length(), 1536)
  assert_eq(norm_2.length(), 5152)
  assert_eq(norm_v.length(), 924)
  assert_eq(norm_rec.length(), 70)
  assert_eq(decomp_1.length(), 1536)
  assert_eq(decomp_2.length(), 1776)
  assert_eq(decomp_v.length(), 6536)
  assert_eq(decomp.length(), 10851)
  assert_eq(comp_key.length(), 928)
  assert_eq(comp_val.length(), 928)
  assert_eq(comp_high.length(), 99)
  assert_eq(case_1.length(), 496)
  assert_eq(case_2.length(), 928)
  assert_eq(case_v.length(), 1304)
  assert_eq(case_rec.length(), 970)
  assert_eq(special_key.length(), 104)
  assert_eq(special_at.length(), 104)
  assert_eq(special.length(), 1135)
  assert_eq(flags_1.length(), 1800)
  assert_eq(flags_2.length(), 3008)
  assert_eq(flags_v.length(), 8864)
  for i in 1..<comp_key.length() {
    assert_true(comp_key[i - 1] < comp_key[i])
  }
  for i in 1..<special_key.length() {
    assert_true(special_key[i - 1] < special_key[i])
  }
}

///|
test "all 33 non-BMP comp_high triples compose via nfc" {
  let mut i = 0
  while i < comp_high.length() {
    let a = comp_high[i]
    let b = comp_high[i + 1]
    let want = comp_high[i + 2]
    assert_eq(compose(a, b), want)
    let sb = StringBuilder()
    write_cp(sb, a)
    write_cp(sb, b)
    let want_sb = StringBuilder()
    write_cp(want_sb, want)
    assert_eq(nfc(sb.to_string()), want_sb.to_string())
    i += 3
  }
}

///|
test "all 928 BMP comp_key pairs compose via compose()" {
  for i in 0..<comp_key.length() {
    let key = comp_key[i]
    let a = key >> 16
    let b = key & 0xFFFFU
    assert_eq(compose(a, b), comp_val[i].reinterpret_as_uint())
  }
}

///|
test "exhaustive sweep over all 1,114,112 Unicode scalar values (0..=0x10FFFF)" {
  let mut id_start_count = 0
  let mut id_cont_count = 0
  let mut cased_count = 0
  let mut lon_count = 0
  let mut nonstarter_count = 0
  let mut cc_sum = 0
  let mut fold_changed = 0
  for cp in 0x0000U..<=0x10FFFFU {
    let ni = norm_of(cp)
    assert_true(ni >= 0 && ni < norm_rec.length())
    let di = decomp_of(cp)
    assert_true(di >= 0 && di < decomp.length())
    let ci = case_of(cp)
    assert_true(ci >= 0 && ci * 5 + 4 < case_rec.length())
    let _ = flags_of(cp)
    if id_start(cp) {
      id_start_count += 1
      // Every ID_Start is also ID_Continue in Unicode
      assert_true(id_continue(cp))
    }
    if id_continue(cp) {
      id_cont_count += 1
    }
    if is_cased(cp) {
      cased_count += 1
    }
    if is_letter_or_number(cp) {
      lon_count += 1
    }
    let cc = combining_class(cp).to_int()
    if cc != 0 {
      nonstarter_count += 1
      cc_sum += cc
    }
    let folded = simple_fold(cp)
    assert_true(folded <= 0x10FFFFU)
    if folded != cp {
      fold_changed += 1
    }
  }
  // Exact differential counts against .upstream/blood-browser/pkg/unorm/unidata.blood (Unicode 17.0.0)
  assert_eq(id_start_count, 145_916)
  assert_eq(id_cont_count, 149_240)
  assert_eq(cased_count, 4_632)
  assert_eq(lon_count, 147_596)
  assert_eq(nonstarter_count, 968)
  assert_eq(cc_sum, 181_285)
  assert_eq(fold_changed, 1_512)
}
