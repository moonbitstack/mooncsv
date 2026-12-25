// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Scalar column kind inferred across a sequence of CSV field values.
#derive(Eq, Debug)
pub(all) enum ScalarKind {
  Empty
  Bool
  Int
  Float
  Str
}

///|
pub impl Show for ScalarKind with fn output(self, logger) {
  match self {
    Empty => logger.write_string("empty")
    Bool => logger.write_string("bool")
    Int => logger.write_string("int")
    Float => logger.write_string("float")
    Str => logger.write_string("str")
  }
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
fn is_bool_text(v : StringView) -> Bool {
  let lower = v.to_lower()
  lower == "true" || lower == "false"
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
  while i < n {
    let c = v[i].to_int()
    if c < 0x30 || c > 0x39 {
      return false
    }
    i += 1
  }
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
      let mut exp_digits = 0
      while i < n {
        let ec = v[i].to_int()
        if ec < 0x30 || ec > 0x39 {
          return false
        }
        exp_digits += 1
        i += 1
      }
      return exp_digits > 0
    } else {
      return false
    }
  }
  digits_before + digits_after > 0
}

///|
fn join_kind(a : ScalarKind, b : ScalarKind) -> ScalarKind {
  match (a, b) {
    (Empty, x) | (x, Empty) => x
    (Str, _) | (_, Str) => Str
    (Int, Float) | (Float, Int) => Float
    (x, y) if x == y => x
    _ => Str
  }
}

///|
/// Infer the narrowest `ScalarKind` covering every non-empty value in `values`
/// (`Empty < Bool`, `Empty < Int < Float < Str`).
pub fn infer_column(values : ArrayView[String]) -> ScalarKind {
  let mut kind = ScalarKind::Empty
  for raw in values {
    let v = trim_ascii(raw)
    if v.length() == 0 {
      continue
    }
    let cell = if is_bool_text(v) {
      ScalarKind::Bool
    } else if is_int_text(v) {
      ScalarKind::Int
    } else if is_float_text(v) {
      ScalarKind::Float
    } else {
      ScalarKind::Str
    }
    kind = join_kind(kind, cell)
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
) -> Array[(String, ScalarKind)] {
  let out : Array[(String, ScalarKind)] = []
  let cols = headers.length()
  for c = 0; c < cols; c = c + 1 {
    let name = headers.get(c).unwrap_or("")
    let col_vals : Array[String] = []
    for row in rows {
      match row.get(c) {
        Some(v) => col_vals.push(v)
        None => ()
      }
    }
    out.push((name, infer_column(col_vals[:])))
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
  for i = 0; i < n; i = i + 1 {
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
