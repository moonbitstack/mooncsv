// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Typed decoding cursor over a single CSV row aligned to a `HeaderMap`.
struct RowCursor {
  headers : HeaderMap
  record : StringRecord
  null_values : Array[String]
}

///|
/// Wrap a `StringRecord` with its `HeaderMap` and optional null sentinel list.
pub fn RowCursor::new(
  headers : HeaderMap,
  record : StringRecord,
  null_values? : ArrayView[String],
) -> RowCursor {
  let nulls = match null_values {
    Some(nv) => nv.to_owned()
    None => default_null_values()
  }
  { headers, record, null_values: nulls, }
}

///|
/// 1-based physical line number of the current row.
pub fn RowCursor::line(self : RowCursor) -> Int32 {
  self.record.line()
}

///|
/// Raw field string at 0-based column index `col`.
pub fn RowCursor::raw_field(self : RowCursor, col : Int32) -> String? {
  self.record.get(col)
}

///|
/// Raw field string addressed by header column `name`.
pub fn RowCursor::raw_by_name(self : RowCursor, name : StringView) -> String? {
  match self.headers.index_of(name) {
    Some(idx) => self.record.get(idx)
    None => None
  }
}

///|
fn RowCursor::col_err(
  self : RowCursor,
  name : StringView,
  msg : String,
) -> Refused {
  InvalidDialect("line \{self.record.line()}, column '\{name}': \{msg}")
}

///|
/// Require a non-null string column named `name`.
pub fn RowCursor::req_str(
  self : RowCursor,
  name : StringView,
) -> String raise Refused {
  match self.opt_str(name) {
    Some(v) => v
    None => raise self.col_err(name, "missing or null string value")
  }
}

///|
/// Read an optional string column named `name`, returning `None` for missing or null tokens.
pub fn RowCursor::opt_str(self : RowCursor, name : StringView) -> String? {
  match self.raw_by_name(name) {
    None => None
    Some(v) =>
      if is_null_token(v[:], self.null_values[:]) {
        None
      } else {
        Some(v)
      }
  }
}

///|
/// Require a 32-bit signed integer column named `name`.
pub fn RowCursor::req_int(
  self : RowCursor,
  name : StringView,
) -> Int32 raise Refused {
  match self.opt_int(name) {
    Some(v) => v
    None => raise self.col_err(name, "missing or null int value")
  }
}

///|
/// Read an optional 32-bit signed integer column named `name`.
pub fn RowCursor::opt_int(
  self : RowCursor,
  name : StringView,
) -> Int32? raise Refused {
  match self.opt_str(name) {
    None => None
    Some(v) => {
      let trimmed = trim_ascii(v)
      let n = @string.parse_int(trimmed) catch {
        _ => raise self.col_err(name, "invalid int '\{v}'")
      }
      Some(n)
    }
  }
}

///|
/// Require a 64-bit signed integer column named `name`.
pub fn RowCursor::req_int64(
  self : RowCursor,
  name : StringView,
) -> Int64 raise Refused {
  match self.opt_int64(name) {
    Some(v) => v
    None => raise self.col_err(name, "missing or null int64 value")
  }
}

///|
/// Read an optional 64-bit signed integer column named `name`.
pub fn RowCursor::opt_int64(
  self : RowCursor,
  name : StringView,
) -> Int64? raise Refused {
  match self.opt_str(name) {
    None => None
    Some(v) => {
      let trimmed = trim_ascii(v)
      let n = @string.parse_int64(trimmed) catch {
        _ => raise self.col_err(name, "invalid int64 '\{v}'")
      }
      Some(n)
    }
  }
}

///|
/// Require a floating-point column named `name`.
pub fn RowCursor::req_float(
  self : RowCursor,
  name : StringView,
) -> Double raise Refused {
  match self.opt_float(name) {
    Some(v) => v
    None => raise self.col_err(name, "missing or null float value")
  }
}

///|
/// Read an optional floating-point column named `name`.
pub fn RowCursor::opt_float(
  self : RowCursor,
  name : StringView,
) -> Double? raise Refused {
  match self.opt_str(name) {
    None => None
    Some(v) => {
      let trimmed = trim_ascii(v)
      let n = @string.parse_double(trimmed) catch {
        _ => raise self.col_err(name, "invalid float '\{v}'")
      }
      Some(n)
    }
  }
}

///|
/// Require a boolean column named `name`.
pub fn RowCursor::req_bool(
  self : RowCursor,
  name : StringView,
) -> Bool raise Refused {
  match self.opt_bool(name) {
    Some(v) => v
    None => raise self.col_err(name, "missing or null bool value")
  }
}

///|
/// Read an optional boolean column named `name`.
pub fn RowCursor::opt_bool(
  self : RowCursor,
  name : StringView,
) -> Bool? raise Refused {
  match self.opt_str(name) {
    None => None
    Some(v) => {
      let lower = trim_ascii(v).to_lower()
      if lower == "true" {
        Some(true)
      } else if lower == "false" {
        Some(false)
      } else {
        raise self.col_err(name, "invalid bool '\{v}'")
      }
    }
  }
}

///|
/// Open typed row codec contract allowing third-party types to decode from `RowCursor`
/// and encode directly to string fields.
pub(open) trait RowCodec {
  fn decode_row(RowCursor) -> Self raise Refused
  fn encode_row(Self) -> Array[String] raise Refused
}

///|
/// Decode CSV/TSV rows into `Array[T]` using `T`'s `RowCodec` implementation.
pub fn[T : RowCodec] decode_rows_with(
  text : StringView,
  dialect~ : Dialect = Dialect::csv(),
  null_values? : ArrayView[String],
) -> Array[T] raise Refused {
  let effective = { ..dialect, has_header: true, }
  let (hdr, rows) = parse_string(text, dialect=effective)
  match hdr {
    None => []
    Some(h) => {
      let hm = HeaderMap::from_headers(h)
      let out : Array[T] = Array(capacity=rows.length())
      for row in rows {
        let cursor = RowCursor::new(hm, row, null_values?)
        out.push(T::decode_row(cursor))
      }
      out
    }
  }
}

///|
/// Encode `rows` with `headers` into CSV/TSV text using `T`'s `RowCodec` implementation.
pub fn[T : RowCodec] encode_rows_with(
  headers : ArrayView[String],
  rows : ArrayView[T],
  dialect~ : Dialect = Dialect::csv(),
  sanitize_formulas~ : Bool = false,
) -> String raise Refused {
  let encoded : Array[Array[String]] = Array(capacity=rows.length())
  for row in rows {
    encoded.push(T::encode_row(row))
  }
  dumps(encoded[:], headers~, dialect~, sanitize_formulas~)
}

///|
/// Decode CSV/TSV rows into `Array[T]` via typed JSON row objects and `FromJson`.
pub fn[T : @json.FromJson] decode_rows(
  text : StringView,
  schema? : ArrayView[(String, ScalarKind)],
  dialect~ : Dialect = Dialect::csv(),
  null_values? : ArrayView[String],
) -> Array[T] raise Refused {
  let json_rows = to_json_rows(text, schema?, dialect~, null_values?)
  let out : Array[T] = Array(capacity=json_rows.length())
  for i, j in json_rows {
    let item : T = @json.from_json(j) catch {
      err => raise InvalidDialect("row \{i + 2}: JSON decode failed: \{err}")
    }
    out.push(item)
  }
  out
}

///|
/// Encode `rows` into CSV/TSV text via `ToJson` objects and `headers`.
pub fn[T : @json.ToJson] encode_rows(
  headers : ArrayView[String],
  rows : ArrayView[T],
  dialect~ : Dialect = Dialect::csv(),
  sanitize_formulas~ : Bool = false,
) -> String raise Refused {
  let json_rows : Array[Json] = Array(capacity=rows.length())
  for row in rows {
    json_rows.push(row.to_json())
  }
  from_json_rows(json_rows[:], headers~, dialect~, sanitize_formulas~)
}
