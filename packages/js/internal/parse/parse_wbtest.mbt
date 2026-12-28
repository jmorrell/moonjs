// Whitebox unit tests ported from parser_tests.blood.

///|
test "the table of names every parser starts with is what hashing them gives" {
  let n = names_new(0)
  let text : Array[Byte] = Array(capacity=seeds_bytes.length() + 8)
  for i in 0..<seeds_bytes.length() {
    text.push(seeds_bytes[i])
  }
  for _ in 0..<8 {
    text.push(b'\x00')
  }
  let mut from = 0
  let mut count = 0
  for i in 0..<seeds_bytes.length() {
    if text[i] != b'\n' {
      continue
    }
    assert_eq(
      names_put(n, [], text, IN_EXTRA, from, i - from).reinterpret_as_int(),
      count,
    )
    assert_eq(n.info[count].word, seed_word[count])
    assert_eq(n.strs[count].from, seed_from[count] | IN_EXTRA)
    assert_eq(n.strs[count].len, seed_len[count])
    let expected_slot = ((seed_hash[count] >> 32) << 32) |
      (count + 1).to_uint64()
    assert_true(n.slots.contains(expected_slot))
    let mask_int = n.mask.to_int()
    let mut at = (seed_hash[count] & n.mask).to_int()
    while (n.slots[at] & 0xFFFF_FFFFUL) != (count + 1).to_uint64() {
      assert_true(n.slots[at] != 0UL)
      at = (at + 1) & mask_int
    }
    from = i + 1
    count += 1
  }
  assert_eq(count, seed_hash.length())
}
