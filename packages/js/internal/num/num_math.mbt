///|
/// The functions of `Math`, with V8's results to the last bit where V8 uses
/// fdlibm (Node 24 is the reference; Chrome 151 answers differently in the last
/// bit of about 5% of values).
///
/// The algorithms and constants are those of Sun's fdlibm as FreeBSD maintains
/// it: "Developed at SunSoft, a Sun Microsystems, Inc. business. Permission to
/// use, copy, modify, and distribute this software is freely granted, provided
/// that this notice is preserved." The order of every operation matters: don't
/// simplify.
const MATH_E : Double = 2.718281828459045

///|
const LN2_HI : Double = 6.93147180369123816490e-01

///|
const LN2_LO : Double = 1.90821492927058770002e-10

///|
const TWO54 : Double = 18014398509481984.0

///|
fn hi_word(x : Double) -> UInt32 {
  (x.reinterpret_as_uint64() >> 32).to_uint()
}

///|
/// The sign-free high word.
fn abs_word(x : Double) -> UInt32 {
  hi_word(x) & 0x7FFF_FFFFU
}

///|
fn lo_word(x : Double) -> UInt32 {
  x.reinterpret_as_uint64().to_uint()
}

///|
fn with_hi(x : Double, h : UInt32) -> Double {
  ((x.reinterpret_as_uint64() & 0xFFFF_FFFFUL) | (h.to_uint64() << 32)).reinterpret_as_double()
}

///|
fn drop_lo(x : Double) -> Double {
  (x.reinterpret_as_uint64() & 0xFFFF_FFFF_0000_0000UL).reinterpret_as_double()
}

///|
/// 2^k for a normal result.
fn pow2(k : Int32) -> Double {
  ((k + 1023).to_int64().reinterpret_as_uint64() << 52).reinterpret_as_double()
}

// ---------------------------------------------------------------- exponentials

///|
pub fn exp(x0 : Double) -> Double {
  let mut x = x0
  let hx = abs_word(x)
  let neg = hi_word(x) >> 31 != 0U
  if hx >= 0x40862E42U {
    if hx >= 0x7FF00000U {
      if x.is_nan() {
        return nan
      }
      return if neg { 0.0 } else { x }
    }
    if x > 7.09782712893383973096e+02 {
      return inf
    }
    if x < -7.45133219101941108420e+02 {
      return 0.0
    }
  }
  let mut hi = 0.0
  let mut lo = 0.0
  let mut k = 0
  if hx > 0x3FD62E42U {
    if hx < 0x3FF0A2B2U {
      if x == 1.0 {
        return MATH_E
      }
      if neg {
        hi = x + LN2_HI
        lo = -LN2_LO
        k = -1
      } else {
        hi = x - LN2_HI
        lo = LN2_LO
        k = 1
      }
    } else {
      k = (1.44269504088896338700e+00 * x + (if neg { -0.5 } else { 0.5 })).to_int()
      let t = k.to_double()
      hi = x - t * LN2_HI
      lo = t * LN2_LO
    }
    x = hi - lo
  } else if hx < 0x3E300000U {
    return 1.0 + x
  }
  let t = x * x
  let c = x -
    t *
    (
      1.66666666666666019037e-01 +
      t *
      (
        -2.77777777770155933842e-03 +
        t *
        (
          6.61375632143793436117e-05 +
          t * (-1.65339022054652515390e-06 + t * 4.13813679705723846039e-08)
        )
      )
    )
  if k == 0 {
    return 1.0 - (x * c / (c - 2.0) - x)
  }
  let y = 1.0 - (lo - x * c / (2.0 - c) - hi)
  if k >= -1021 {
    if k == 1024 {
      return y * 2.0 * 8.98846567431158e307
    }
    return y * pow2(k)
  }
  y * pow2(k + 1000) * 9.33263618503218878990e-302
}

///|
pub fn expm1(x0 : Double) -> Double {
  let mut x = x0
  let hx = abs_word(x)
  let neg = hi_word(x) >> 31 != 0U
  if hx >= 0x4043687AU {
    if hx >= 0x40862E42U {
      if hx >= 0x7FF00000U {
        if x.is_nan() {
          return nan
        }
        return if neg { -1.0 } else { x }
      }
      if x > 7.09782712893383973096e+02 {
        return inf
      }
    }
    if neg {
      return -1.0
    }
  }
  let mut k = 0
  let mut c = 0.0
  if hx > 0x3FD62E42U {
    let mut hi = 0.0
    let mut lo = 0.0
    if hx < 0x3FF0A2B2U {
      if neg {
        hi = x + LN2_HI
        lo = -LN2_LO
        k = -1
      } else {
        hi = x - LN2_HI
        lo = LN2_LO
        k = 1
      }
    } else {
      k = (1.44269504088896338700e+00 * x + (if neg { -0.5 } else { 0.5 })).to_int()
      let t = k.to_double()
      hi = x - t * LN2_HI
      lo = t * LN2_LO
    }
    x = hi - lo
    c = hi - x - lo
  } else if hx < 0x3C900000U {
    return x
  }
  let hfx = 0.5 * x
  let hxs = x * hfx
  let r1 = 1.0 +
    hxs *
    (
      -3.33333333333331316428e-02 +
      hxs *
      (
        1.58730158725481460165e-03 +
        hxs *
        (
          -7.93650757867487942473e-05 +
          hxs * (4.00821782732936239552e-06 + hxs * -2.01099218183624371326e-07)
        )
      )
    )
  let t = 3.0 - r1 * hfx
  let mut e = hxs * ((r1 - t) / (6.0 - x * t))
  if k == 0 {
    return x - (x * e - hxs)
  }
  let twopk = if k == 1024 { inf } else { pow2(k) }
  e = x * (e - c) - c
  e -= hxs
  if k == -1 {
    return 0.5 * (x - e) - 0.5
  }
  if k == 1 {
    if x < -0.25 {
      return -2.0 * (e - (x + 0.5))
    }
    return 1.0 + 2.0 * (x - e)
  }
  if k <= -2 || k > 56 {
    let mut y = 1.0 - (e - x)
    if k == 1024 {
      y = y * 2.0 * 8.98846567431158e307
    } else {
      y = y * twopk
    }
    return y - 1.0
  }
  if k < 20 {
    let t2 = 1.0 - pow2(0 - k)
    let y = t2 - (e - x)
    return y * twopk
  }
  let t2 = pow2(0 - k)
  let mut y = x - (e + t2)
  y += 1.0
  y * twopk
}

// ---------------------------------------------------------------- logarithms

///|
pub fn log(x0 : Double) -> Double {
  let mut x = x0
  let mut hx = hi_word(x).reinterpret_as_int()
  let mut k = 0
  if hx < 0x00100000 {
    if x == 0.0 {
      return neg_inf
    }
    if hx < 0 {
      return nan
    }
    k -= 54
    x *= TWO54
    hx = hi_word(x).reinterpret_as_int()
  }
  if hx >= 0x7FF00000 {
    return x + x
  }
  k += (hx >> 20) - 1023
  hx = hx & 0x000FFFFF
  let i = (hx + 0x95F64) & 0x100000
  x = with_hi(x, (hx | (i ^ 0x3FF00000)).reinterpret_as_uint())
  k += i >> 20
  let f = x - 1.0
  let dk = k.to_double()
  if (0x000FFFFF & (2 + hx)) < 3 {
    if f == 0.0 {
      if k == 0 {
        return 0.0
      }
      return dk * LN2_HI + dk * LN2_LO
    }
    let r = f * f * (0.5 - 0.33333333333333333 * f)
    if k == 0 {
      return f - r
    }
    return dk * LN2_HI - (r - dk * LN2_LO - f)
  }
  let s = f / (2.0 + f)
  let z = s * s
  let w = z * z
  let t1 = w *
    (
      3.999999999940941908e-01 +
      w * (2.222219843214978396e-01 + w * 1.531383769920937332e-01)
    )
  let t2 = z *
    (
      6.666666666666735130e-01 +
      w *
      (
        2.857142874366239149e-01 +
        w * (1.818357216161805012e-01 + w * 1.479819860511658591e-01)
      )
    )
  let r = t2 + t1
  if ((hx - 0x6147A) | (0x6B851 - hx)) > 0 {
    let hfsq = 0.5 * f * f
    if k == 0 {
      return f - (hfsq - s * (hfsq + r))
    }
    return dk * LN2_HI - (hfsq - (s * (hfsq + r) + dk * LN2_LO) - f)
  }
  if k == 0 {
    return f - s * (f - r)
  }
  dk * LN2_HI - (s * (f - r) - dk * LN2_LO - f)
}

///|
pub fn log1p(x : Double) -> Double {
  let hx = hi_word(x).reinterpret_as_int()
  let ax = hx & 0x7FFFFFFF
  let mut k = 1
  let mut f = 0.0
  let mut hu = 1
  let mut c = 0.0
  if hx < 0x3FDA827A {
    if ax >= 0x3FF00000 {
      if x == -1.0 {
        return neg_inf
      }
      return nan
    }
    if ax < 0x3E200000 {
      if ax < 0x3C900000 {
        return x
      }
      return x - x * x * 0.5
    }
    if hx > 0 || hx <= 0xBFD2BEC4U.reinterpret_as_int() {
      k = 0
      f = x
      hu = 1
    }
  }
  if hx >= 0x7FF00000 {
    return x + x
  }
  if k != 0 {
    let mut u = 0.0
    if hx < 0x43400000 {
      u = 1.0 + x
      hu = hi_word(u).reinterpret_as_int()
      k = (hu >> 20) - 1023
      c = if k > 0 { 1.0 - (u - x) } else { x - (u - 1.0) }
      c /= u
    } else {
      u = x
      hu = hi_word(u).reinterpret_as_int()
      k = (hu >> 20) - 1023
      c = 0.0
    }
    hu = hu & 0x000FFFFF
    if hu < 0x6A09E {
      u = with_hi(u, (hu | 0x3FF00000).reinterpret_as_uint())
    } else {
      k += 1
      u = with_hi(u, (hu | 0x3FE00000).reinterpret_as_uint())
      hu = (0x00100000 - hu) >> 2
    }
    f = u - 1.0
  }
  let dk = k.to_double()
  let hfsq = 0.5 * f * f
  if hu == 0 {
    if f == 0.0 {
      if k == 0 {
        return 0.0
      }
      c += dk * LN2_LO
      return dk * LN2_HI + c
    }
    let r = hfsq * (1.0 - 0.66666666666666666 * f)
    if k == 0 {
      return f - r
    }
    return dk * LN2_HI - (r - (dk * LN2_LO + c) - f)
  }
  let s = f / (2.0 + f)
  let z = s * s
  let r = z *
    (
      6.666666666666735130e-01 +
      z *
      (
        3.999999999940941908e-01 +
        z *
        (
          2.857142874366239149e-01 +
          z *
          (
            2.222219843214978396e-01 +
            z *
            (
              1.818357216161805012e-01 +
              z * (1.531383769920937332e-01 + z * 1.479819860511658591e-01)
            )
          )
        )
      )
    )
  if k == 0 {
    return f - (hfsq - s * (hfsq + r))
  }
  dk * LN2_HI - (hfsq - (s * (hfsq + r) + (dk * LN2_LO + c)) - f)
}

///|
pub fn log2(x0 : Double) -> Double {
  let mut x = x0
  let mut hx = hi_word(x).reinterpret_as_int()
  let mut k = 0
  if hx < 0x00100000 {
    if x == 0.0 {
      return neg_inf
    }
    if hx < 0 {
      return nan
    }
    k -= 54
    x *= TWO54
    hx = hi_word(x).reinterpret_as_int()
  }
  if hx >= 0x7FF00000 {
    return x + x
  }
  if x == 1.0 {
    return 0.0
  }
  k += (hx >> 20) - 1023
  hx = hx & 0x000FFFFF
  let i = (hx + 0x95F64) & 0x100000
  x = with_hi(x, (hx | (i ^ 0x3FF00000)).reinterpret_as_uint())
  k += i >> 20
  let y = k.to_double()
  let f = x - 1.0
  let hfsq = 0.5 * f * f
  // log1p(f) - (f - hfsq)
  let s = f / (2.0 + f)
  let z = s * s
  let w = z * z
  let t1 = w *
    (
      3.999999999940941908e-01 +
      w * (2.222219843214978396e-01 + w * 1.531383769920937332e-01)
    )
  let t2 = z *
    (
      6.666666666666735130e-01 +
      w *
      (
        2.857142874366239149e-01 +
        w * (1.818357216161805012e-01 + w * 1.479819860511658591e-01)
      )
    )
  let r = s * (hfsq + (t2 + t1))
  let hi = drop_lo(f - hfsq)
  let lo = f - hi - hfsq + r
  let val_hi = hi * 1.44269504072144627571e+00
  let mut val_lo = (lo + hi) * 1.67517131648865118353e-10 +
    lo * 1.44269504072144627571e+00
  let sum = y + val_hi
  val_lo += y - sum + val_hi
  val_lo + sum
}

///|
pub fn log10(x0 : Double) -> Double {
  let mut x = x0
  let mut hx = hi_word(x).reinterpret_as_int()
  let mut k = 0
  if hx < 0x00100000 {
    if x == 0.0 {
      return neg_inf
    }
    if hx < 0 {
      return nan
    }
    k -= 54
    x *= TWO54
    hx = hi_word(x).reinterpret_as_int()
  }
  if hx >= 0x7FF00000 {
    return x + x
  }
  if x == 1.0 {
    return 0.0
  }
  k += (hx >> 20) - 1023
  let i = if k < 0 { 1 } else { 0 }
  let y = (k + i).to_double()
  x = with_hi(
    x,
    ((hx & 0x000FFFFF) | ((0x3FF - i) << 20)).reinterpret_as_uint(),
  )
  let z = y * 3.69423907715893078616e-13 + 4.34294481903251816668e-01 * log(x)
  z + y * 3.01029995663611771306e-01
}

///|
pub fn cbrt(x : Double) -> Double {
  let hx = abs_word(x)
  if hx >= 0x7FF00000U {
    return x + x
  }
  let sign = x.reinterpret_as_uint64() & 0x8000_0000_0000_0000UL
  let mut t = if hx < 0x00100000U {
    if x == 0.0 {
      return x
    }
    let h = abs_word(TWO54 * x)
    (sign | ((h / 3U + 696219795U).to_uint64() << 32)).reinterpret_as_double()
  } else {
    (sign | ((hx / 3U + 715094163U).to_uint64() << 32)).reinterpret_as_double()
  }
  let r = t * t * (t / x)
  t = t *
    (
      1.87595182427177009643 +
      r * (-1.88497979543377169875 + r * 1.621429720105354466140) +
      r * r * r * (-0.758397934778766047437 + r * 0.145996192886612446982)
    )
  t = ((t.reinterpret_as_uint64() + 0x8000_0000UL) & 0xFFFF_FFFF_C000_0000UL).reinterpret_as_double()
  let s = t * t
  let mut q = x / s
  let w = t + t
  q = (q - t) / (w + q)
  t + t * q
}

// ---------------------------------------------------------------- hyperbolic functions

///|
pub fn sinh(x : Double) -> Double {
  let h = if x < 0.0 { -0.5 } else { 0.5 }
  let ax = x.abs()
  if ax < 22.0 {
    if ax < 3.725290298461914e-9 {
      return x
    }
    let t = expm1(ax)
    if ax < 1.0 {
      return h * (2.0 * t - t * t / (t + 1.0))
    }
    return h * (t + t / (t + 1.0))
  }
  if ax < 709.7822265625 {
    return h * exp(ax)
  }
  if ax <= 710.4758600739439 {
    let w = exp(0.5 * ax)
    return h * w * w
  }
  x * inf
}

///|
pub fn cosh(x : Double) -> Double {
  let ix = abs_word(x)
  let ax = x.abs()
  if ix < 0x40360000U {
    if ix < 0x3FD62E43U {
      let t = expm1(ax)
      let w = 1.0 + t
      if ix < 0x3C800000U {
        return w
      }
      return 1.0 + t * t / (w + w)
    }
    let t = exp(ax)
    return 0.5 * t + 0.5 / t
  }
  if ix < 0x40862E42U {
    return 0.5 * exp(ax)
  }
  if ax <= 710.4758600739439 {
    let w = exp(0.5 * ax)
    let t = 0.5 * w
    return t * w
  }
  if ix >= 0x7FF00000U {
    return x * x
  }
  inf
}

///|
pub fn tanh(x : Double) -> Double {
  let ix = abs_word(x)
  if x.is_nan() {
    return nan
  }
  let mut z = 1.0
  if ix < 0x40360000U {
    if ix < 0x3E300000U {
      return x
    }
    if ix >= 0x3FF00000U {
      let t = expm1(2.0 * x.abs())
      z = 1.0 - 2.0 / (t + 2.0)
    } else {
      let t = expm1(-2.0 * x.abs())
      z = -t / (t + 2.0)
    }
  }
  if x < 0.0 {
    -z
  } else {
    z
  }
}

///|
pub fn asinh(x : Double) -> Double {
  let ix = abs_word(x)
  if ix >= 0x7FF00000U {
    return x + x
  }
  if ix < 0x3E300000U {
    return x
  }
  let ax = x.abs()
  let w = if ix > 0x41B00000U {
    log(ax) + 6.93147180559945286227e-01
  } else if ix > 0x40000000U {
    log(2.0 * ax + 1.0 / ((x * x + 1.0).sqrt() + ax))
  } else {
    let t = x * x
    log1p(ax + t / (1.0 + (1.0 + t).sqrt()))
  }
  if x < 0.0 {
    -w
  } else {
    w
  }
}

///|
pub fn acosh(x : Double) -> Double {
  if !(x >= 1.0) {
    return nan
  }
  let hx = hi_word(x)
  if hx >= 0x41B00000U {
    if hx >= 0x7FF00000U {
      return x + x
    }
    return log(x) + 6.93147180559945286227e-01
  }
  if x == 1.0 {
    return 0.0
  }
  if hx > 0x40000000U {
    let t = x * x
    return log(2.0 * x - 1.0 / (x + (t - 1.0).sqrt()))
  }
  let t = x - 1.0
  log1p(t + (2.0 * t + t * t).sqrt())
}

///|
pub fn atanh(x : Double) -> Double {
  let ax = x.abs()
  if !(ax <= 1.0) {
    return nan
  }
  if ax == 1.0 {
    return x / 0.0
  }
  if ax < 3.725290298461914e-9 {
    return x
  }
  let t = if ax < 0.5 {
    let t0 = ax + ax
    0.5 * log1p(t0 + t0 * ax / (1.0 - ax))
  } else {
    0.5 * log1p((ax + ax) / (1.0 - ax))
  }
  if x < 0.0 {
    -t
  } else {
    t
  }
}

// ---------------------------------------------------------------- inverse trigonometry

///|
const PIO2_HI : Double = 1.57079632679489655800e+00

///|
const PIO2_LO : Double = 6.12323399573676603587e-17

///|
/// The rational approximation asin and acos share.
fn asin_r(z : Double) -> Double {
  let p = z *
    (
      1.66666666666666657415e-01 +
      z *
      (
        -3.25565818622400915405e-01 +
        z *
        (
          2.01212532134862925881e-01 +
          z *
          (
            -4.00555345006794114027e-02 +
            z * (7.91534994289814532176e-04 + z * 3.47933107596021167570e-05)
          )
        )
      )
    )
  let q = 1.0 +
    z *
    (
      -2.40339491173441421878e+00 +
      z *
      (
        2.02094576023350569471e+00 +
        z * (-6.88283971605453293030e-01 + z * 7.70381505559019352791e-02)
      )
    )
  p / q
}

///|
pub fn asin(x : Double) -> Double {
  let ix = abs_word(x)
  let ax = x.abs()
  if ix >= 0x3FF00000U {
    if ax == 1.0 {
      return x * PIO2_HI + x * PIO2_LO
    }
    return nan
  }
  if ix < 0x3FE00000U {
    if ix < 0x3E400000U {
      return x
    }
    let t = x * x
    return x + x * asin_r(t)
  }
  let mut w = 1.0 - ax
  let mut t = w * 0.5
  let r = asin_r(t)
  let s = t.sqrt()
  if ix >= 0x3FEF3333U {
    t = PIO2_HI - (2.0 * (s + s * r) - PIO2_LO)
  } else {
    w = drop_lo(s)
    let c = (t - w * w) / (s + w)
    let p = 2.0 * s * r - (PIO2_LO - 2.0 * c)
    let q = 7.85398163397448278999e-01 - 2.0 * w
    t = 7.85398163397448278999e-01 - (p - q)
  }
  if x > 0.0 {
    t
  } else {
    -t
  }
}

///|
pub fn acos(x : Double) -> Double {
  let ix = abs_word(x)
  if ix >= 0x3FF00000U {
    if x == 1.0 {
      return 0.0
    }
    if x == -1.0 {
      return 3.14159265358979311600e+00 + 2.0 * PIO2_LO
    }
    return nan
  }
  if ix < 0x3FE00000U {
    if ix <= 0x3C600000U {
      return PIO2_HI + PIO2_LO
    }
    let r = asin_r(x * x)
    return PIO2_HI - (x - (PIO2_LO - x * r))
  }
  if x < 0.0 {
    let z = (1.0 + x) * 0.5
    let s = z.sqrt()
    let r = asin_r(z)
    let w = r * s - PIO2_LO
    return 3.14159265358979311600e+00 - 2.0 * (s + w)
  }
  let z = (1.0 - x) * 0.5
  let s = z.sqrt()
  let df = drop_lo(s)
  let c = (z - df * df) / (s + df)
  let r = asin_r(z)
  let w = r * s + c
  2.0 * (df + w)
}

///|
let atan_hi : ReadOnlyArray[Double] = [
  4.63647609000806093515e-01, 7.85398163397448278999e-01, 9.82793723247329054082e-01,
  1.57079632679489655800e+00,
]

///|
let atan_lo : ReadOnlyArray[Double] = [
  2.26987774529616870924e-17, 3.06161699786838301793e-17, 1.39033110312309984516e-17,
  6.12323399573676603587e-17,
]

///|
pub fn atan(x0 : Double) -> Double {
  let mut x = x0
  let ix = abs_word(x)
  let neg = x < 0.0
  if ix >= 0x44100000U {
    if x.is_nan() {
      return nan
    }
    let r = atan_hi[3] + atan_lo[3]
    return if neg { -r } else { r }
  }
  let mut id = 9
  if ix < 0x3FDC0000U {
    if ix < 0x3E400000U {
      return x
    }
  } else {
    x = x.abs()
    if ix < 0x3FF30000U {
      if ix < 0x3FE60000U {
        id = 0
        x = (2.0 * x - 1.0) / (2.0 + x)
      } else {
        id = 1
        x = (x - 1.0) / (x + 1.0)
      }
    } else if ix < 0x40038000U {
      id = 2
      x = (x - 1.5) / (1.0 + 1.5 * x)
    } else {
      id = 3
      x = -1.0 / x
    }
  }
  let z = x * x
  let w = z * z
  let s1 = z *
    (
      3.33333333333329318027e-01 +
      w *
      (
        1.42857142725034663711e-01 +
        w *
        (
          9.09088713343650656196e-02 +
          w *
          (
            6.66107313738753120669e-02 +
            w * (4.97687799461593236017e-02 + w * 1.62858201153657823623e-02)
          )
        )
      )
    )
  let s2 = w *
    (
      -1.99999999998764832476e-01 +
      w *
      (
        -1.11111104054623557880e-01 +
        w *
        (
          -7.69187620504482999495e-02 +
          w * (-5.83357013379057348645e-02 + w * -3.65315727442169155270e-02)
        )
      )
    )
  if id == 9 {
    return x - x * (s1 + s2)
  }
  let r = atan_hi[id] - (x * (s1 + s2) - atan_lo[id] - x)
  if neg {
    -r
  } else {
    r
  }
}

///|
pub fn atan2(y : Double, x : Double) -> Double {
  if x.is_nan() || y.is_nan() {
    return nan
  }
  if x == 1.0 {
    return atan(y)
  }
  let ix = abs_word(x).reinterpret_as_int()
  let iy = abs_word(y).reinterpret_as_int()
  let mut m = (y.reinterpret_as_uint64() >> 63) |
    ((x.reinterpret_as_uint64() >> 62) & 2UL)
  let pi = 3.1415926535897931160E+00
  let tiny = 1.0e-300
  if y == 0.0 {
    if m < 2UL {
      return y
    }
    return if m == 2UL { pi + tiny } else { -pi - tiny }
  }
  if x == 0.0 {
    return if (m & 1UL) == 1UL { -PIO2_HI - tiny } else { PIO2_HI + tiny }
  }
  if ix == 0x7FF00000 {
    if iy == 0x7FF00000 {
      if m == 0UL {
        return 7.8539816339744827900E-01 + tiny
      }
      if m == 1UL {
        return -7.8539816339744827900E-01 - tiny
      }
      if m == 2UL {
        return 3.0 * 7.8539816339744827900E-01 + tiny
      }
      return -3.0 * 7.8539816339744827900E-01 - tiny
    }
    if m == 0UL {
      return 0.0
    }
    if m == 1UL {
      return -0.0
    }
    return if m == 2UL { pi + tiny } else { -pi - tiny }
  }
  if iy == 0x7FF00000 {
    return if (m & 1UL) == 1UL { -PIO2_HI - tiny } else { PIO2_HI + tiny }
  }
  let k = (iy - ix) >> 20
  let z = if k > 60 {
    m = m & 1UL
    PIO2_HI + 0.5 * 1.2246467991473531772E-16
  } else if (m & 2UL) != 0UL && k < -60 {
    0.0
  } else {
    atan((y / x).abs())
  }
  if m == 0UL {
    return z
  }
  if m == 1UL {
    return -z
  }
  if m == 2UL {
    return pi - (z - 1.2246467991473531772E-16)
  }
  z - 1.2246467991473531772E-16 - pi
}

// ---------------------------------------------------------------- trigonometry

///|
fn k_sin(x : Double, y : Double, tail : Bool) -> Double {
  let ix = abs_word(x)
  if ix < 0x3E400000U {
    return x
  }
  let z = x * x
  let v = z * x
  let r = 8.33333333332248946124e-03 +
    z *
    (
      -1.98412698298579493134e-04 +
      z *
      (
        2.75573137070700676789e-06 +
        z * (-2.50507602534068634195e-08 + z * 1.58969099521155010221e-10)
      )
    )
  if !tail {
    return x + v * (-1.66666666666666324348e-01 + z * r)
  }
  x - (z * (0.5 * y - v * r) - y - v * -1.66666666666666324348e-01)
}

///|
fn k_cos(x : Double, y : Double) -> Double {
  let ix = abs_word(x)
  if ix < 0x3E400000U {
    return 1.0
  }
  let z = x * x
  let r = z *
    (
      4.16666666666666019037e-02 +
      z *
      (
        -1.38888888888741095749e-03 +
        z *
        (
          2.48015872894767294178e-05 +
          z *
          (
            -2.75573143513906633035e-07 +
            z * (2.08757232129817482790e-09 + z * -1.13596475577881948265e-11)
          )
        )
      )
    )
  if ix < 0x3FD33333U {
    return 1.0 - (0.5 * z - (z * r - x * y))
  }
  let qx = if ix > 0x3FE90000U {
    0.28125
  } else {
    ((ix - 0x00200000U).to_uint64() << 32).reinterpret_as_double()
  }
  let iz = 0.5 * z - qx
  let a = 1.0 - qx
  a - (iz - (z * r - x * y))
}

///|
/// tan for `odd == false`, -1/tan otherwise.
fn k_tan(x0 : Double, y0 : Double, odd : Bool) -> Double {
  let mut x = x0
  let mut y = y0
  let hx = hi_word(x)
  let ix = hx & 0x7FFFFFFFU
  if ix < 0x3E300000U {
    if !odd {
      return x
    }
    if x == 0.0 {
      return inf
    }
    let w = x + y
    let z = drop_lo(w)
    let v = y - (z - x)
    let a = -1.0 / w
    let t = drop_lo(a)
    let s = 1.0 + t * z
    return t + a * (s + t * v)
  }
  let big = ix >= 0x3FE59428U
  if big {
    if hx >> 31 != 0U {
      x = -x
      y = -y
    }
    let z = 7.85398163397448278999e-01 - x
    let w = 3.06161699786838301793e-17 - y
    x = z + w
    y = 0.0
  }
  let mut z = x * x
  let mut w = z * z
  let mut r = 1.33333333333201242699e-01 +
    w *
    (
      2.18694882948595424599e-02 +
      w *
      (
        3.59207910759131235356e-03 +
        w *
        (
          5.88041240820264096874e-04 +
          w * (7.81794442939557092300e-05 + w * -1.85586374855275456654e-05)
        )
      )
    )
  let mut v = z *
    (
      5.39682539762260521377e-02 +
      w *
      (
        8.86323982359930005737e-03 +
        w *
        (
          1.45620945432529025516e-03 +
          w *
          (
            2.46463134818469906812e-04 +
            w * (7.14072491382608190305e-05 + w * 2.590730518636337e-05)
          )
        )
      )
    )
  let mut s = z * x
  r = y + z * (s * (r + v) + y)
  r += 3.33333333333334091986e-01 * s
  w = x + r
  if big {
    let iy = if odd { -1.0 } else { 1.0 }
    let sign = if hx >> 31 != 0U { -1.0 } else { 1.0 }
    return sign * (iy - 2.0 * (x - (w * w / (w + iy) - r)))
  }
  if !odd {
    return w
  }
  z = drop_lo(w)
  v = r - (z - x)
  let a = -1.0 / w
  let t = drop_lo(a)
  s = 1.0 + t * z
  t + a * (s + t * v)
}

///|
/// A reduced argument: `x = n * pi/2 + (a + b)`, with `n` modulo 4.
priv struct Reduced {
  n : UInt32
  a : Double
  b : Double
}

///|
const PIO2_1 : Double = 1.57079632673412561417e+00

///|
const PIO2_1T : Double = 6.07710050650619224932e-11

///|
const PIO2_2 : Double = 6.07710050630396597660e-11

///|
const PIO2_2T : Double = 2.02226624879595063154e-21

///|
const PIO2_3 : Double = 2.02226624871116645580e-21

///|
const PIO2_3T : Double = 8.47842766036889956997e-32

///|
/// `x` is finite and beyond pi/4.
fn reduce(x : Double) -> Reduced {
  let ix = abs_word(x)
  let neg = x < 0.0
  if ix < 0x4002D97CU {
    // One step does.
    let s = if neg { -1.0 } else { 1.0 }
    let mut z = x - s * PIO2_1
    let near = ix == 0x3FF921FBU
    let mut t = PIO2_1T
    if near {
      z -= s * PIO2_2
      t = PIO2_2T
    }
    let a = z - s * t
    let b = z - a - s * t
    return { n: if neg { 3U } else { 1U }, a, b, }
  }
  if ix <= 0x413921FBU {
    let mut t = x.abs()
    let n = (t * 6.36619772367581382433e-01 + 0.5).to_int()
    let f = n.to_double()
    let mut r = t - f * PIO2_1
    let mut w = f * PIO2_1T
    let mut a = r - w
    let j = (ix >> 20).reinterpret_as_int()
    let mut i = j - ((hi_word(a) >> 20) & 0x7FFU).reinterpret_as_int()
    if i > 16 {
      t = r
      w = f * PIO2_2
      r = t - w
      w = f * PIO2_2T - (t - r - w)
      a = r - w
      i = j - ((hi_word(a) >> 20) & 0x7FFU).reinterpret_as_int()
      if i > 49 {
        t = r
        w = f * PIO2_3
        r = t - w
        w = f * PIO2_3T - (t - r - w)
        a = r - w
      }
    }
    let b = r - a - w
    if neg {
      return { n: (0 - n).reinterpret_as_uint() & 3U, a: -a, b: -b, }
    }
    return { n: n.reinterpret_as_uint() & 3U, a, b, }
  }
  reduce_big(x)
}

///|
/// 2/pi in chunks of 24 bits: enough for the largest double.
let two_over_pi : ReadOnlyArray[Int32] = [
  0xA2F983, 0x6E4E44, 0x1529FC, 0x2757D1, 0xF534DD, 0xC0DB62, 0x95993C, 0x439041,
  0xFE5163, 0xABDEBB, 0xC561B7, 0x246E3A, 0x424DD2, 0xE00649, 0x2EEA09, 0xD1921C,
  0xFE1DEB, 0x1CB129, 0xA73EE8, 0x8235F5, 0x2EBB44, 0x84E99C, 0x7026B4, 0x5F7E41,
  0x3991D6, 0x398353, 0x39F49C, 0x845F8B, 0xBDF928, 0x3B1FF8, 0x97FFDE, 0x05980F,
  0xEF2F11, 0x8B5A0A, 0x6D1F6D, 0x367ECF, 0x27CB09, 0xB74F46, 0x3F669E, 0x5FEA2D,
  0x7527BA, 0xC7EBE5, 0xF17B3D, 0x0739F7, 0x8A5292, 0xEA6BFB, 0x5FB11F, 0x8D5D08,
  0x560330, 0x46FC7B,
]

///|
/// pi/2 in chunks of 24 bits.
let pio2_chunks : ReadOnlyArray[Double] = [
  1.570796251296997, 7.549789415861596e-08, 5.390302529957765e-15, 3.282003415807913e-22,
  1.270655753080676e-29,
]

///|
const TWO24 : Double = 16777216.0

///|
const TWON24 : Double = 5.960464477539062500e-08

///|
/// fdlibm's `__kernel_rem_pio2` for doubles: multiplies by just the chunks of
/// 2/pi that matter, and by more of them when the result nearly cancels.
fn reduce_big(x : Double) -> Reduced {
  let ix = abs_word(x)
  let e0 = (ix >> 20).to_int64() - 1046L
  let mut z = (((ix.to_int64() - (e0 << 20)).reinterpret_as_uint64() << 32) |
  lo_word(x).to_uint64()).reinterpret_as_double()
  let tx = FixedArray::make(3, 0.0)
  tx[0] = z.trunc()
  z = (z - tx[0]) * TWO24
  tx[1] = z.trunc()
  tx[2] = (z - tx[1]) * TWO24
  let jx = if tx[2] != 0.0 { 2 } else if tx[1] != 0.0 { 1 } else { 0 }
  let jv = if e0 > 3L { ((e0 - 3L) / 24L).to_int() } else { 0 }
  let q0 = e0 - 24L * (jv.to_int64() + 1L)
  let q = FixedArray::make(24, 0.0)
  let iq = FixedArray::make(24, 0)
  for i in 0..<5 {
    q[i] = pi_term(tx, jx, jv + i)
  }
  let mut jz = 4
  let mut n = 0
  let mut ih = 0
  while true {
    // Split the products into 24-bit digits, least significant first.
    z = q[jz]
    let mut j = jz
    for i in 0..<jz {
      let fw = (TWON24 * z).trunc()
      iq[i] = (z - TWO24 * fw).to_int()
      z = q[j - 1] + fw
      j -= 1
    }
    z = z * exp2i(q0)
    z -= 8.0 * (z * 0.125).floor()
    n = z.to_int()
    z -= n.to_double()
    ih = 0
    if q0 > 0L {
      let i = iq[jz - 1] >> (24L - q0).to_int()
      n += i
      iq[jz - 1] -= i << (24L - q0).to_int()
      ih = iq[jz - 1] >> (23L - q0).to_int()
    } else if q0 == 0L {
      ih = iq[jz - 1] >> 23
    } else if z >= 0.5 {
      ih = 2
    }
    if ih > 0 {
      // More than half a quarter turn: subtract from one.
      n += 1
      let mut carry = false
      for i in 0..<jz {
        let d = iq[i]
        if carry {
          iq[i] = 0xFFFFFF - d
        } else if d != 0 {
          carry = true
          iq[i] = 0x1000000 - d
        }
      }
      if q0 == 1L {
        iq[jz - 1] = iq[jz - 1] & 0x7FFFFF
      } else if q0 == 2L {
        iq[jz - 1] = iq[jz - 1] & 0x3FFFFF
      }
      if ih == 2 {
        z = 1.0 - z
        if carry {
          z -= exp2i(q0)
        }
      }
    }
    if z != 0.0 {
      break
    }
    let mut any = 0
    for i in 4..<jz {
      any = any | iq[i]
    }
    if any != 0 {
      break
    }
    let mut k = 1
    while k < 4 && iq[4 - k] == 0 {
      k += 1
    }
    if jz + k >= 24 {
      break
    }
    for i in (jz + 1)..<=(jz + k) {
      q[i] = pi_term(tx, jx, jv + i)
    }
    jz += k
  }
  let mut e = q0
  if z == 0.0 {
    jz -= 1
    e -= 24L
    while jz > 0 && iq[jz] == 0 {
      jz -= 1
      e -= 24L
    }
  } else {
    z = z * exp2i(0L - q0)
    if z >= TWO24 {
      let fw = (TWON24 * z).trunc()
      iq[jz] = (z - TWO24 * fw).to_int()
      jz += 1
      e += 24L
      iq[jz] = fw.to_int()
    } else {
      iq[jz] = z.to_int()
    }
  }
  let mut scale = exp2i(e)
  let mut i = jz + 1
  while i > 0 {
    i -= 1
    q[i] = scale * iq[i].to_double()
    scale *= TWON24
  }
  let fq = FixedArray::make(24, 0.0)
  i = jz + 1
  while i > 0 {
    i -= 1
    let mut fw = 0.0
    let mut k = 0
    while k <= 4 && k <= jz - i {
      fw += pio2_chunks[k] * q[i + k]
      k += 1
    }
    fq[jz - i] = fw
  }
  let mut a = 0.0
  i = jz + 1
  while i > 0 {
    i -= 1
    a += fq[i]
  }
  let mut b = fq[0] - a
  for k in 1..<=jz {
    b += fq[k]
  }
  if ih != 0 {
    a = -a
    b = -b
  }
  if x < 0.0 {
    return { n: (0 - n).reinterpret_as_uint() & 3U, a: -a, b: -b, }
  }
  { n: n.reinterpret_as_uint() & 3U, a, b, }
}

///|
/// Digit `i` of the product of the argument's chunks and 2/pi.
fn pi_term(tx : FixedArray[Double], jx : Int32, i : Int32) -> Double {
  let mut fw = 0.0
  for j in 0..<=jx {
    if i >= j && i - j < 50 {
      fw += tx[j] * two_over_pi[i - j].to_double()
    }
  }
  fw
}

///|
pub fn sin(x : Double) -> Double {
  let ix = abs_word(x)
  if ix <= 0x3FE921FBU {
    return k_sin(x, 0.0, false)
  }
  if ix >= 0x7FF00000U {
    return nan
  }
  let r = reduce(x)
  match r.n {
    0U => k_sin(r.a, r.b, true)
    1U => k_cos(r.a, r.b)
    2U => -k_sin(r.a, r.b, true)
    _ => -k_cos(r.a, r.b)
  }
}

///|
pub fn cos(x : Double) -> Double {
  let ix = abs_word(x)
  if ix <= 0x3FE921FBU {
    return k_cos(x, 0.0)
  }
  if ix >= 0x7FF00000U {
    return nan
  }
  let r = reduce(x)
  match r.n {
    0U => k_cos(r.a, r.b)
    1U => -k_sin(r.a, r.b, true)
    2U => -k_cos(r.a, r.b)
    _ => k_sin(r.a, r.b, true)
  }
}

///|
pub fn tan(x : Double) -> Double {
  let ix = abs_word(x)
  if ix <= 0x3FE921FBU {
    return k_tan(x, 0.0, false)
  }
  if ix >= 0x7FF00000U {
    return nan
  }
  let r = reduce(x)
  k_tan(r.a, r.b, (r.n & 1U) == 1U)
}
