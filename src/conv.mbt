// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Convert a single CSV cell string into a typed `Json` scalar according to `kind`.
pub fn cell_to_json(
  text : String,
  kind : ScalarKind,
  null_values? : ArrayView[String],
) -> Json {
  let nulls = match null_values {
    Some(nv) => nv
    None => default_null_values()[:]
  }
  let trimmed = trim_ascii(text)
  if trimmed.length() == 0 || is_null_token(trimmed, nulls) {
    return Json::null()
  }
  match kind {
    Empty => Json::null()
    Bool => {
      let lower = trimmed.to_lower()
      if lower == "true" {
        Json::boolean(true)
      } else if lower == "false" {
        Json::boolean(false)
      } else {
        Json::string(text)
      }
    }
    Int => {
      let n = @string.parse_int(trimmed) catch {
        _ => return Json::string(text)
      }
      Json::number(n.to_double())
    }
    Int64 => {
      let n = @string.parse_int64(trimmed) catch {
        _ => return Json::string(text)
      }
      Json::number(n.to_double())
    }
    Float | Float64 => {
      let n = @string.parse_double(trimmed) catch {
        _ => return Json::string(text)
      }
      if n.is_finite() {
        Json::number(n)
      } else {
        Json::string(text)
      }
    }
    IsoDate | IsoTimestamp | Str => Json::string(text)
  }
}

///|
fn write_json_str(buf : StringBuilder, s : String) -> Unit {
  buf.write_char('"')
  for ch in s {
    match ch {
      '"' => buf.write_string("\\\"")
      '\\' => buf.write_string("\\\\")
      '\b' => buf.write_string("\\b")
      '\u{0c}' => buf.write_string("\\f")
      '\n' => buf.write_string("\\n")
      '\r' => buf.write_string("\\r")
      '\t' => buf.write_string("\\t")
      c if c.to_int() < 0x20 => {
        let code = c.to_int()
        let hex = "0123456789abcdef"
        buf.write_string("\\u00")
        buf.write_char(hex[(code >> 4) & 0x0f].to_int().unsafe_to_char())
        buf.write_char(hex[code & 0x0f].to_int().unsafe_to_char())
      }
      c => buf.write_char(c)
    }
  }
  buf.write_char('"')
}

///|
fn write_json(buf : StringBuilder, value : Json) -> Unit {
  match value {
    Null => buf.write_string("null")
    True => buf.write_string("true")
    False => buf.write_string("false")
    Number(n, repr~) =>
      match repr {
        Some(r) => buf.write_string(r)
        None =>
          if n.is_finite() {
            buf.write_string(n.to_string())
          } else {
            buf.write_string("null")
          }
      }
    String(s) => write_json_str(buf, s)
    Array(items) => {
      buf.write_char('[')
      for i, item in items {
        if i > 0 {
          buf.write_char(',')
        }
        write_json(buf, item)
      }
      buf.write_char(']')
    }
    Object(map) => {
      buf.write_char('{')
      let mut first = true
      map.each(fn(k, v) {
        if !first {
          buf.write_char(',')
        }
        first = false
        write_json_str(buf, k)
        buf.write_char(':')
        write_json(buf, v)
      })
      buf.write_char('}')
    }
  }
}

///|
fn encode_json(value : Json) -> String {
  let buf = StringBuilder()
  write_json(buf, value)
  buf.to_string()
}

///|
/// Format a `Json` scalar value back into its CSV cell string representation.
pub fn json_to_cell(value : Json) -> String {
  match value {
    Null => ""
    True => "true"
    False => "false"
    String(s) => s
    Number(n, ..) => {
      let as_int = n.to_int64()
      if n.is_finite() && as_int.to_double() == n {
        as_int.to_string()
      } else {
        n.to_string()
      }
    }
    other => encode_json(other)
  }
}

///|
/// Convert CSV/TSV text with headers into typed `Json` row objects.
///
/// When `schema` is omitted, column scalar kinds are inferred from the rows using
/// `infer_schema` and `null_values`.
pub fn to_json_rows(
  text : StringView,
  schema? : ArrayView[(String, ScalarKind)],
  dialect~ : Dialect = Dialect::csv(),
  null_values? : ArrayView[String],
) -> Array[Json] raise Refused {
  let effective = { ..dialect, has_header: true, }
  let (hdr, rows) = parse_string(text, dialect=effective)
  match hdr {
    None => []
    Some(headers) => {
      let kinds_map : Map[String, ScalarKind] = Map([])
      match schema {
        Some(explicit) =>
          for pair in explicit {
            kinds_map[pair.0] = pair.1
          }
        None => {
          let inferred = infer_schema(headers, rows[:], null_values?)
          for pair in inferred {
            kinds_map[pair.0] = pair.1
          }
        }
      }
      let out : Array[Json] = Array(capacity=rows.length())
      for row in rows {
        let obj : Map[String, Json] = Map([])
        for c in 0..<headers.length() {
          let col_name = headers.get(c).unwrap_or("")
          let kind = kinds_map.get(col_name).unwrap_or(Str)
          let cell = row.get(c).unwrap_or("")
          obj[col_name] = cell_to_json(cell, kind, null_values?)
        }
        out.push(Json::object(obj))
      }
      out
    }
  }
}

///|
/// Convert an array of `Json` row objects into CSV/TSV text, preserving `headers` column order.
pub fn from_json_rows(
  rows : ArrayView[Json],
  headers? : ArrayView[String],
  dialect~ : Dialect = Dialect::csv(),
  sanitize_formulas~ : Bool = false,
) -> String raise Refused {
  let cols : Array[String] = match headers {
    Some(h) => h.to_owned()
    None => {
      let discovered : Array[String] = []
      let seen : Map[String, Bool] = Map([])
      for item in rows {
        if item is Object(map) {
          for k, _ in map {
            if seen.get(k) is None {
              seen[k] = true
              discovered.push(k)
            }
          }
        }
      }
      discovered
    }
  }
  let out_rows : Array[Array[String]] = Array(capacity=rows.length())
  for i, item in rows {
    match item {
      Object(map) => {
        let cells : Array[String] = Array(capacity=cols.length())
        for col in cols {
          let cell = match map.get(col) {
            Some(v) => json_to_cell(v)
            None => ""
          }
          cells.push(cell)
        }
        out_rows.push(cells)
      }
      _ => raise InvalidDialect("JSON row \{i} must be an object")
    }
  }
  dumps(out_rows[:], headers=cols[:], dialect~, sanitize_formulas~)
}
