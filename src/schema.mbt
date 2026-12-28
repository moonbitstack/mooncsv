// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Scalar column kind inferred across a sequence of CSV field values.
#derive(Eq, Debug)
pub(all) enum ScalarKind {
  Empty
  Bool
  Int
  Int64
  Float
  Float64
  IsoDate
  IsoTimestamp
  Str
}

///|
pub impl Show for ScalarKind with fn output(self, logger) {
  match self {
    Empty => logger.write_string("empty")
    Bool => logger.write_string("bool")
    Int => logger.write_string("int")
    Int64 => logger.write_string("int64")
    Float => logger.write_string("float")
    Float64 => logger.write_string("float64")
    IsoDate => logger.write_string("date")
    IsoTimestamp => logger.write_string("timestamp")
    Str => logger.write_string("str")
  }
}

///|
/// Default null sentinel tokens treated as missing values during type inference and conversion.
pub fn default_null_values() -> Array[String] {
  ["", "NA", "N/A", "null", "NULL", "NaN"]
}

///|
fn trim_ascii(s : String) -> StringView {
  let n = s.length()
  let mut start = 0
  while start < n {
    let c = s[start].to_int()
    if c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A {
      start += 1
    } else {
      break
    }
  }
  let mut end = n
  while end > start {
    let c = s[end - 1].to_int()
    if c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A {
      end -= 1
    } else {
      break
    }
  }
  s[start:end]
}

///|
/// Return `true` when `value` matches any sentinel in `null_values` after ASCII trimming.
pub fn is_null_token(
  value : StringView,
  null_values : ArrayView[String],
) -> Bool {
  let target = trim_ascii(value.to_owned()).to_owned()
  for tok in null_values {
    if target == tok {
      return true
    }
  }
  false
}

///|
fn is_bool_text(v : StringView) -> Bool {
  let lower = v.to_lower()
  lower == "true" || lower == "false"
}

///|
fn is_digits(v : StringView, start : Int32, end : Int32) -> Bool {
  if start >= end || end > v.length() {
    return false
  }
  for i in start..<end {
    let c = v[i].to_int()
    if c < 0x30 || c > 0x39 {
      return false
    }
  }
  true
}

///|
fn parse_two_digits(v : StringView, start : Int32) -> Int32 {
  (v[start].to_int() - 0x30) * 10 + (v[start + 1].to_int() - 0x30)
}

///|
fn is_iso_date(v : StringView) -> Bool {
  if v.length() != 10 {
    return false
  }
  if v[4].to_int() != 0x2D || v[7].to_int() != 0x2D {
    return false
  }
  if !is_digits(v, 0, 4) || !is_digits(v, 5, 7) || !is_digits(v, 8, 10) {
    return false
  }
  let month = parse_two_digits(v, 5)
  let day = parse_two_digits(v, 8)
  month >= 1 && month <= 12 && day >= 1 && day <= 31
}

///|
fn is_iso_timestamp(v : StringView) -> Bool {
  let n = v.length()
  if n < 16 {
    return false
  }
  if !is_iso_date(v[0:10]) {
    return false
  }
  let sep = v[10].to_int()
  if sep != 0x54 && sep != 0x20 && sep != 0x74 {
    return false
  }
  if !is_digits(v, 11, 13) || v[13].to_int() != 0x3A || !is_digits(v, 14, 16) {
    return false
  }
  let hh = parse_two_digits(v, 11)
  let mm = parse_two_digits(v, 14)
  if hh > 23 || mm > 59 {
    return false
  }
  let mut i = 16
  if i < n && v[i].to_int() == 0x3A {
    if i + 3 > n || !is_digits(v, i + 1, i + 3) {
      return false
    }
    if parse_two_digits(v, i + 1) > 60 {
      return false
    }
    i = i + 3
    if i < n && v[i].to_int() == 0x2E {
      i = i + 1
      let frac_start = i
      while i < n && v[i].to_int() >= 0x30 && v[i].to_int() <= 0x39 {
        i = i + 1
      }
      if i == frac_start {
        return false
      }
    }
  }
  if i == n {
    return true
  }
  let tz = v[i].to_int()
  if tz == 0x5A || tz == 0x7A {
    return i + 1 == n
  }
  if tz == 0x2B || tz == 0x2D {
    if i + 6 == n &&
      is_digits(v, i + 1, i + 3) &&
      v[i + 3].to_int() == 0x3A &&
      is_digits(v, i + 4, i + 6) {
      return true
    }
    if i + 5 == n && is_digits(v, i + 1, i + 5) {
      return true
    }
  }
  false
}

///|
fn is_int_text(v : StringView) -> Bool {
  let n = v.length()
  if n == 0 {
    return false
  }
  let mut i = 0
  let first = v[0].to_int()
  if first == 0x2B || first == 0x2D {
    i = 1
    if n == 1 {
      return false
    }
  }
  is_digits(v, i, n)
}

///|
fn fits_int32(v : StringView) -> Bool {
  let _ = @string.parse_int(v) catch { _ => return false }
  true
}

///|
fn fits_int64(v : StringView) -> Bool {
  let _ = @string.parse_int64(v) catch { _ => return false }
  true
}

///|
fn is_float_text(v : StringView) -> Bool {
  let n = v.length()
  if n == 0 {
    return false
  }
  let mut i = 0
  let first = v[0].to_int()
  if first == 0x2B || first == 0x2D {
    i = 1
    if i >= n {
      return false
    }
  }
  let mut digits_before = 0
  let mut digits_after = 0
  let mut seen_dot = false
  let mut seen_exp = false
  while i < n {
    let c = v[i].to_int()
    if c >= 0x30 && c <= 0x39 {
      if seen_dot {
        digits_after += 1
      } else {
        digits_before += 1
      }
      i += 1
    } else if c == 0x2E && !seen_dot && !seen_exp {
      seen_dot = true
      i += 1
    } else if (c == 0x65 || c == 0x45) && !seen_exp {
      if digits_before + digits_after == 0 {
        return false
      }
      seen_exp = true
      i += 1
      if i < n && (v[i].to_int() == 0x2B || v[i].to_int() == 0x2D) {
        i += 1
      }
      let exp_start = i
      while i < n {
        let ec = v[i].to_int()
        if ec < 0x30 || ec > 0x39 {
          return false
        }
        i += 1
      }
      return i > exp_start
    } else {
      return false
    }
  }
  digits_before + digits_after > 0
}

///|
fn classify_cell(v : StringView) -> ScalarKind {
  if is_bool_text(v) {
    Bool
  } else if is_int_text(v) {
    if fits_int32(v) {
      Int
    } else if fits_int64(v) {
      Int64
    } else {
      Float64
    }
  } else if is_float_text(v) {
    Float
  } else if is_iso_date(v) {
    IsoDate
  } else if is_iso_timestamp(v) {
    IsoTimestamp
  } else {
    Str
  }
}

///|
fn join_kind(a : ScalarKind, b : ScalarKind) -> ScalarKind {
  match (a, b) {
    (Empty, x) | (x, Empty) => x
    (Str, _) | (_, Str) => Str
    (x, y) if x == y => x
    (Int, Int64) | (Int64, Int) => Int64
    (Int, Float) | (Float, Int) => Float
    (Int64, Float) | (Float, Int64) => Float64
    (Int, Float64) | (Float64, Int) => Float64
    (Int64, Float64) | (Float64, Int64) => Float64
    (Float, Float64) | (Float64, Float) => Float64
    (IsoDate, IsoTimestamp) | (IsoTimestamp, IsoDate) => IsoTimestamp
    _ => Str
  }
}

///|
/// Infer the narrowest `ScalarKind` covering every non-null value in `values`
/// (`Empty < Bool`, `Empty < Int < Int64 < Float64`, `Int < Float < Float64`,
/// `Empty < IsoDate < IsoTimestamp < Str`).
pub fn infer_column(
  values : ArrayView[String],
  null_values? : ArrayView[String],
) -> ScalarKind {
  let nulls = match null_values {
    Some(nv) => nv
    None => default_null_values()[:]
  }
  let mut kind = ScalarKind::Empty
  for raw in values {
    let v = trim_ascii(raw)
    if v.length() == 0 || is_null_token(v, nulls) {
      continue
    }
    kind = join_kind(kind, classify_cell(v))
    if kind == Str {
      return Str
    }
  }
  kind
}

///|
/// Infer `(column_name, ScalarKind)` pairs across `rows` aligned to `headers`.
pub fn infer_schema(
  headers : StringRecord,
  rows : ArrayView[StringRecord],
  null_values? : ArrayView[String],
) -> Array[(String, ScalarKind)] {
  let out : Array[(String, ScalarKind)] = []
  let cols = headers.length()
  for c in 0..<cols {
    let name = headers.get(c).unwrap_or("")
    let col_vals : Array[String] = []
    for row in rows {
      match row.get(c) {
        Some(v) => col_vals.push(v)
        None => ()
      }
    }
    out.push((name, infer_column(col_vals[:], null_values?)))
  }
  out
}

///|
/// Bind this record's positional fields onto `headers` as a `Map[String, String]`.
pub fn StringRecord::to_map(
  self : StringRecord,
  headers~ : StringRecord,
) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  let n = if headers.length() < self.length() {
    headers.length()
  } else {
    self.length()
  }
  for i in 0..<n {
    match (headers.get(i), self.get(i)) {
      (Some(k), Some(v)) => out[k] = v
      _ => ()
    }
  }
  out
}

///|
/// Parse a CSV/TSV string with headers directly into `Array[Map[String, String]]`.
pub fn loads_maps(
  input : StringView,
  dialect~ : Dialect = Dialect::csv(),
) -> Array[Map[String, String]] raise Refused {
  let effective = { ..dialect, has_header: true, }
  let (hdr, rows) = parse_string(input, dialect=effective)
  match hdr {
    None => []
    Some(headers) => {
      let out : Array[Map[String, String]] = Array(capacity=rows.length())
      for r in rows {
        out.push(r.to_map(headers~))
      }
      out
    }
  }
}
