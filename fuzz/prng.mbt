// Deterministic SplitMix64 PRNG, byte/string mutators, and MJSN CRC32 helper.

///|
struct Rng {
  mut state : UInt64
}

///|
fn splitmix64_mix(x0 : UInt64) -> UInt64 {
  let mut z = x0 + 0x9E37_79B9_7F4A_7C15UL
  z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9UL
  z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EBUL
  z ^ (z >> 31)
}

///|
fn Rng::for_case(master_seed : UInt64, target_id : Int, case_idx : Int) -> Rng {
  let mixed = splitmix64_mix(
    master_seed ^
    (target_id.to_uint64() * 0xD6E8_FEB8_6659_FD93UL) ^
    (case_idx.to_uint64() * 0xA076_1D64_78BD_642FUL),
  )
  { state: mixed }
}

///|
fn Rng::next_u64(self : Rng) -> UInt64 {
  self.state = self.state + 0x9E37_79B9_7F4A_7C15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9UL
  z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EBUL
  z ^ (z >> 31)
}

///|
fn Rng::next_int(self : Rng, bound : Int) -> Int {
  if bound <= 1 {
    return 0
  }
  (self.next_u64() % bound.to_uint64()).to_int()
}

///|
fn Rng::next_range(self : Rng, lo : Int, hi : Int) -> Int {
  if hi <= lo {
    return lo
  }
  lo + self.next_int(hi - lo + 1)
}

///|
fn Rng::next_bool(self : Rng) -> Bool {
  (self.next_u64() & 1UL) != 0UL
}

///|
fn Rng::chance(self : Rng, num : Int, den : Int) -> Bool {
  self.next_int(den) < num
}

///|
fn Rng::next_byte(self : Rng) -> Byte {
  (self.next_u64() & 0xFFUL).to_byte()
}

///|
fn[T] Rng::pick_ro(self : Rng, items : ReadOnlyArray[T]) -> T {
  items[self.next_int(items.length())]
}

///|
fn unit_str(u : Int) -> String {
  let sb = StringBuilder(capacity=1)
  sb.write_char(u.unsafe_to_char())
  sb.to_string()
}

///|
let interesting_bytes : ReadOnlyArray[Byte] = [
  b'\x00', b'\x01', b'\x02', b'\x03', b'\x04', b'\x07', b'\x08', b'\x0F',
  b'\x10', b'\x1F', b'\x20', b'\x7E', b'\x7F', b'\x80', b'\x81', b'\x82',
  b'\x8F', b'\x90', b'\x9F', b'\xFE', b'\xFF',
]

///|
let interesting_varints : ReadOnlyArray[Bytes] = [
  b"\x00",
  b"\x01",
  b"\x7f",
  b"\x80\x01",
  b"\xff\x7f",
  b"\x80\x80\x01",
  b"\xff\xff\x7f",
  b"\xff\xff\xff\x7f",
  b"\xff\xff\xff\xff\x07", // 0x7FFFFFFF
  b"\xff\xff\xff\xff\x0f", // 0xFFFFFFFF
  b"\x80\x80\x80\x80\x08", // 0x80000000
  b"\x80\x80\x80\x80\x10", // u32 overflow
  b"\xff\xff\xff\xff\xff\xff\xff\xff\xff\x01", // u64 max
  b"\xff\xff\xff\xff\xff\xff\xff\xff\xff\x02", // u64 overflow
  b"\x80\x80\x80\x80\x80\x80\x80\x80\x80\x80\x80", // unterminated
]

///|
let crc32_nibbles : ReadOnlyArray[UInt32] = [
  0x0000_0000U, 0x1DB7_1064U, 0x3B6E_20C8U, 0x26D9_30ACU, 0x76DC_4190U, 0x6B6B_51F4U,
  0x4DB2_6158U, 0x5005_713CU, 0xEDB8_8320U, 0xF00F_9344U, 0xD6D6_A3E8U, 0xCB61_B38CU,
  0x9B64_C2B0U, 0x86D3_D2D4U, 0xA00A_E278U, 0xBDBDF21CU,
]

///|
fn crc32_step(crc : UInt32, b : UInt32) -> UInt32 {
  let c1 = crc32_nibbles[((crc ^ b) & 15U).reinterpret_as_int()] ^ (crc >> 4)
  crc32_nibbles[((c1 ^ (b >> 4)) & 15U).reinterpret_as_int()] ^ (c1 >> 4)
}

///|
fn recompute_mjsn_crc32(buf : Array[Byte]) -> Unit {
  if buf.length() < 12 {
    return
  }
  let mut crc = 0xFFFF_FFFFU
  for i = 12; i < buf.length(); i = i + 1 {
    crc = crc32_step(crc, buf[i].to_uint())
  }
  crc = crc ^ 0xFFFF_FFFFU
  buf[8] = crc.to_byte()
  buf[9] = (crc >> 8).to_byte()
  buf[10] = (crc >> 16).to_byte()
  buf[11] = (crc >> 24).to_byte()
}

///|
fn bytes_to_arr(bs : Bytes) -> Array[Byte] {
  let out : Array[Byte] = Array(capacity=bs.length())
  for i = 0; i < bs.length(); i = i + 1 {
    out.push(bs[i])
  }
  out
}

///|
fn write_uleb32(out : Array[Byte], v0 : UInt32) -> Unit {
  let mut v = v0
  while true {
    let b = (v & 0x7FU).to_byte()
    v = v >> 7
    if v == 0U {
      out.push(b)
      break
    } else {
      out.push((b.to_int() | 0x80).to_byte())
    }
  }
}

///|
fn zigzag32(v : Int) -> UInt32 {
  let u = v.reinterpret_as_uint()
  let sign = if v < 0 { 0xFFFF_FFFFU } else { 0U }
  (u << 1) ^ sign
}

///|
/// Surgical 1- or 2-byte in-place mutation that preserves overall length/framing
/// so a high fraction of inputs reach deep structural validation and VM execution.
fn mutate_bytes_surgical(
  rng : Rng,
  seed_blob : Bytes,
  min_offset : Int,
) -> Array[Byte] {
  let buf = bytes_to_arr(seed_blob)
  let len = buf.length()
  if len <= min_offset {
    return buf
  }
  let edits = if rng.chance(3, 4) { 1 } else { 2 }
  for _e = 0; _e < edits; _e = _e + 1 {
    let pos = rng.next_range(min_offset, len - 1)
    let cur = buf[pos].to_int()
    match rng.next_int(6) {
      0 => {
        // Flip a low bit (0..6) to avoid creating bogus varint continuation bits
        let bit = 1 << rng.next_int(7)
        buf[pos] = (cur ^ bit).to_byte()
      }
      1 => {
        // Flip any bit (0..7)
        let bit = 1 << rng.next_int(8)
        buf[pos] = (cur ^ bit).to_byte()
      }
      2 => {
        // Small delta +/- 1..4 keeping high bit clear when cur < 128
        let d = rng.next_range(1, 4) * (if rng.next_bool() { 1 } else { -1 })
        let nv = if cur < 128 {
          let x = cur + d
          if x < 0 { 0 } else if x > 127 { 127 } else { x }
        } else {
          (cur + d) & 0xFF
        }
        buf[pos] = nv.to_byte()
      }
      3 =>
        // Small non-varint tag/index value 0..24
        buf[pos] = rng.next_range(0, 24).to_byte()
      4 =>
        // Interesting byte
        buf[pos] = rng.pick_ro(interesting_bytes)
      _ =>
        // Swap two neighboring bytes
        if pos + 1 < len {
          let tmp = buf[pos]
          buf[pos] = buf[pos + 1]
          buf[pos + 1] = tmp
        } else {
          buf[pos] = rng.next_byte()
        }
    }
  }
  buf
}

///|
fn mutate_bytes_generic(
  rng : Rng,
  seed_blob : Bytes,
  other_blob : Bytes,
  min_offset : Int,
) -> Array[Byte] {
  let buf = bytes_to_arr(seed_blob)
  let ops = rng.next_range(1, 6)
  for _o = 0; _o < ops; _o = _o + 1 {
    let len = buf.length()
    let lo = if min_offset < len { min_offset } else { 0 }
    let kind = rng.next_int(11)
    if kind == 0 && len > lo {
      // Single bit flip
      let pos = rng.next_range(lo, len - 1)
      let bit = (1 << rng.next_int(8)).to_byte()
      buf[pos] = (buf[pos].to_int() ^ bit.to_int()).to_byte()
    } else if kind == 1 && len > lo {
      // Overwrite byte with interesting value
      let pos = rng.next_range(lo, len - 1)
      buf[pos] = rng.pick_ro(interesting_bytes)
    } else if kind == 2 && len > lo {
      // Overwrite byte with random value
      let pos = rng.next_range(lo, len - 1)
      buf[pos] = rng.next_byte()
    } else if kind == 3 && len > lo {
      // Arithmetic delta (+/- 1..16)
      let pos = rng.next_range(lo, len - 1)
      let delta = rng.next_range(1, 16) * (if rng.next_bool() { 1 } else { -1 })
      buf[pos] = ((buf[pos].to_int() + delta) & 0xFF).to_byte()
    } else if kind == 4 && len > lo {
      // Inject extreme ULEB128/varint sequence
      let pos = rng.next_range(lo, len - 1)
      let vi = rng.pick_ro(interesting_varints)
      if rng.next_bool() {
        // Overwrite in place
        for j = 0; j < vi.length() && pos + j < buf.length(); j = j + 1 {
          buf[pos + j] = vi[j]
        }
      } else {
        // Insert
        let next : Array[Byte] = Array(capacity=len + vi.length())
        for j = 0; j < pos; j = j + 1 {
          next.push(buf[j])
        }
        for j = 0; j < vi.length(); j = j + 1 {
          next.push(vi[j])
        }
        for j = pos; j < len; j = j + 1 {
          next.push(buf[j])
        }
        buf.clear()
        for b in next {
          buf.push(b)
        }
      }
    } else if kind == 5 && len > lo + 1 {
      // Truncate at random point
      let cut = rng.next_range(lo, len - 1)
      while buf.length() > cut {
        let _ = buf.pop()
      }
    } else if kind == 6 && len > lo + 2 {
      // Delete a slice
      let pos = rng.next_range(lo, len - 1)
      let del_len = rng.next_range(1, if len - pos < 16 { len - pos } else { 16 })
      let next : Array[Byte] = Array(capacity=len - del_len)
      for j = 0; j < pos; j = j + 1 {
        next.push(buf[j])
      }
      for j = pos + del_len; j < len; j = j + 1 {
        next.push(buf[j])
      }
      buf.clear()
      for b in next {
        buf.push(b)
      }
    } else if kind == 7 && len < 32768 {
      // Insert random bytes
      let pos = if len > lo { rng.next_range(lo, len) } else { len }
      let ins_len = rng.next_range(1, 16)
      let next : Array[Byte] = Array(capacity=len + ins_len)
      for j = 0; j < pos; j = j + 1 {
        next.push(buf[j])
      }
      for _j = 0; _j < ins_len; _j = _j + 1 {
        next.push(
          if rng.next_bool() {
            rng.pick_ro(interesting_bytes)
          } else {
            rng.next_byte()
          },
        )
      }
      for j = pos; j < len; j = j + 1 {
        next.push(buf[j])
      }
      buf.clear()
      for b in next {
        buf.push(b)
      }
    } else if kind == 8 && len > lo + 4 && len < 32768 {
      // Duplicate chunk
      let src = rng.next_range(lo, len - 2)
      let clen = rng.next_range(1, if len - src < 32 { len - src } else { 32 })
      let dst = rng.next_range(lo, len)
      let next : Array[Byte] = Array(capacity=len + clen)
      for j = 0; j < dst; j = j + 1 {
        next.push(buf[j])
      }
      for j = 0; j < clen; j = j + 1 {
        next.push(buf[src + j])
      }
      for j = dst; j < len; j = j + 1 {
        next.push(buf[j])
      }
      buf.clear()
      for b in next {
        buf.push(b)
      }
    } else if kind == 9 && other_blob.length() > lo + 2 && len > lo {
      // Splice tail from another valid blob
      let cut1 = rng.next_range(lo, len)
      let cut2 = rng.next_range(lo, other_blob.length() - 1)
      let next : Array[Byte] = Array(
        capacity=cut1 + (other_blob.length() - cut2),
      )
      for j = 0; j < cut1; j = j + 1 {
        next.push(buf[j])
      }
      for j = cut2; j < other_blob.length(); j = j + 1 {
        next.push(other_blob[j])
      }
      buf.clear()
      for b in next {
        buf.push(b)
      }
    } else if len >= lo + 4 {
      // Overwrite 4 bytes with interesting u32 (0, 1, 0x7FFFFFFF, 0xFFFFFFFF, etc.)
      let pos = rng.next_range(lo, len - 4)
      let val = match rng.next_int(6) {
        0 => 0U
        1 => 1U
        2 => 0x7FFF_FFFFU
        3 => 0x8000_0000U
        4 => 0xFFFF_FFFFU
        _ => rng.next_u64().to_uint()
      }
      buf[pos] = val.to_byte()
      buf[pos + 1] = (val >> 8).to_byte()
      buf[pos + 2] = (val >> 16).to_byte()
      buf[pos + 3] = (val >> 24).to_byte()
    }
  }
  buf
}

///|
fn bytes_to_hex(bs : Bytes, max_bytes : Int) -> String {
  let hex = "0123456789abcdef"
  let n = if bs.length() < max_bytes { bs.length() } else { max_bytes }
  let sb = StringBuilder(capacity=n * 2 + 16)
  for i = 0; i < n; i = i + 1 {
    let b = bs[i].to_int()
    sb.write_char(hex.code_unit_at((b >> 4) & 15).to_int().unsafe_to_char())
    sb.write_char(hex.code_unit_at(b & 15).to_int().unsafe_to_char())
  }
  if bs.length() > max_bytes {
    sb.write_string("...(\{bs.length()}B)")
  }
  sb.to_string()
}

///|
fn json_escape(s : String) -> String {
  let hex = "0123456789abcdef"
  let sb = StringBuilder(capacity=s.length() + 8)
  sb.write_char('"')
  for i = 0; i < s.length(); i = i + 1 {
    let u = s.code_unit_at(i).to_int()
    if u == 34 {
      sb.write_string("\\\"")
    } else if u == 92 {
      sb.write_string("\\\\")
    } else if u == 10 {
      sb.write_string("\\n")
    } else if u == 13 {
      sb.write_string("\\r")
    } else if u == 9 {
      sb.write_string("\\t")
    } else if u < 32 || (u >= 0xD800 && u <= 0xDFFF) {
      sb.write_string("\\u")
      sb.write_char(hex.code_unit_at((u >> 12) & 15).to_int().unsafe_to_char())
      sb.write_char(hex.code_unit_at((u >> 8) & 15).to_int().unsafe_to_char())
      sb.write_char(hex.code_unit_at((u >> 4) & 15).to_int().unsafe_to_char())
      sb.write_char(hex.code_unit_at(u & 15).to_int().unsafe_to_char())
    } else {
      sb.write_char(u.unsafe_to_char())
    }
  }
  sb.write_char('"')
  sb.to_string()
}
