// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Pre-bound column-name-to-index lookup table built from a CSV header record.
struct HeaderMap {
  names_arr : Array[String]
  index_map : Map[String, Int32]
}

///|
/// Build a `HeaderMap` from a parsed `StringRecord`.
pub fn HeaderMap::from_headers(headers : StringRecord) -> HeaderMap {
  let names_arr : Array[String] = []
  let index_map : Map[String, Int32] = Map([])
  for i in 0..<headers.length() {
    let name = headers.get(i).unwrap_or("")
    names_arr.push(name)
    if index_map.get(name) is None {
      index_map[name] = i
    }
  }
  { names_arr, index_map, }
}

///|
/// Look up the 0-based column index of `name`, or `None` if absent.
pub fn HeaderMap::index_of(self : HeaderMap, name : StringView) -> Int32? {
  self.index_map.get(name.to_owned())
}

///|
/// Whether `name` exists in the header map.
pub fn HeaderMap::contains(self : HeaderMap, name : StringView) -> Bool {
  self.index_of(name) is Some(_)
}

///|
/// Number of columns indexed by this header map.
pub fn HeaderMap::length(self : HeaderMap) -> Int32 {
  self.names_arr.length()
}

///|
/// View of all header column names in original positional order.
pub fn HeaderMap::names(self : HeaderMap) -> ArrayView[String] {
  self.names_arr[:]
}

///|
/// Pushdown column projection keeping only selected column indices in order.
struct Projection {
  cols : Array[Int32]
}

///|
/// Build a `Projection` selecting all columns `[0, width)`.
pub fn Projection::all(width : Int32) -> Projection {
  let cols : Array[Int32] = []
  for i in 0..<width {
    cols.push(i)
  }
  { cols, }
}

///|
/// Build a `Projection` from explicit 0-based column indices.
pub fn Projection::by_indices(
  indices : ArrayView[Int32],
) -> Projection raise Refused {
  let cols : Array[Int32] = []
  for idx in indices {
    if idx < 0 {
      raise InvalidDialect(
        "projection column index must be non-negative: \{idx}",
      )
    }
    cols.push(idx)
  }
  { cols, }
}

///|
/// Build a `Projection` resolving column names against `headers`.
pub fn Projection::by_names(
  headers : HeaderMap,
  names : ArrayView[String],
) -> Projection raise Refused {
  let cols : Array[Int32] = []
  for name in names {
    match headers.index_of(name) {
      Some(i) => cols.push(i)
      None => raise InvalidDialect("projection column not found: \"\{name}\"")
    }
  }
  { cols, }
}

///|
/// Number of columns selected by this projection.
pub fn Projection::selected_count(self : Projection) -> Int32 {
  self.cols.length()
}

///|
/// View of the selected 0-based column indices.
pub fn Projection::indices(self : Projection) -> ArrayView[Int32] {
  self.cols[:]
}

///|
/// Project a `ByteRecord` down to the selected columns without touching unselected fields.
pub fn Projection::select_byte_record(
  self : Projection,
  rec : ByteRecord,
) -> ByteRecord {
  let fields : Array[BytesView] = []
  for idx in self.cols {
    fields.push(rec.get(idx).unwrap_or(b""))
  }
  ByteRecord::from_fields(fields[:], line=rec.line())
}

///|
/// Project a `StringRecord` down to the selected columns.
pub fn Projection::select_string_record(
  self : Projection,
  rec : StringRecord,
) -> StringRecord {
  let fields : Array[String] = []
  for idx in self.cols {
    fields.push(rec.get(idx).unwrap_or(""))
  }
  StringRecord::of(fields[:], line=rec.line())
}

///|
/// Project a `FlatRecord` down to a `ByteRecord` containing only selected columns.
pub fn Projection::select_flat(
  self : Projection,
  rec : FlatRecord,
) -> ByteRecord {
  let fields : Array[BytesView] = []
  for idx in self.cols {
    fields.push(rec.get(idx).unwrap_or(b""))
  }
  ByteRecord::from_fields(fields[:], line=rec.line())
}

///|
/// Parse CSV/TSV bytes while projecting only columns selected by `projection`.
///
/// Unselected columns are skipped directly at the byte-scan level without
/// copying or UTF-8 validation, so malformed UTF-8 in unselected columns does
/// not fail decoding.
pub fn parse_projected_bytes(
  data : BytesView,
  projection : Projection,
  dialect~ : Dialect = Dialect::csv(),
) -> Array[ByteRecord] raise Refused {
  dialect.validate()
  let max_sel = {
    let mut m = -1
    for c in projection.cols {
      if c > m {
        m = c
      }
    }
    m
  }
  let want = Array::make(if max_sel >= 0 { max_sel + 1 } else { 0 }, false)
  for c in projection.cols {
    want[c] = true
  }
  let out : Array[ByteRecord] = []
  let n = data.length()
  let mut i = if dialect.bom &&
    n >= 3 &&
    data[0] == b'\xef' &&
    data[1] == b'\xbb' &&
    data[2] == b'\xbf' {
    3
  } else {
    0
  }
  let mut line_no = 1
  let mut is_first_row = true
  while i < n {
    if data[i] == b'\r' || data[i] == b'\n' {
      if data[i] == b'\r' && i + 1 < n && data[i + 1] == b'\n' {
        i = i + 1
      }
      i = i + 1
      line_no = line_no + 1
      continue
    }
    let rec_line = line_no
    let row_bufs : Map[Int32, Bytes] = Map([])
    let mut col = 0
    while true {
      let keep = col < want.length() && want[col]
      let fbuf = if keep { Some(Buffer(capacity=16)) } else { None }
      if i < n && data[i] == dialect.quote {
        i = i + 1
        let mut closed = false
        while i < n {
          let b = data[i]
          if b == dialect.quote {
            if dialect.double_quote && i + 1 < n && data[i + 1] == dialect.quote {
              match fbuf {
                Some(fb) => fb.write_byte(b)
                None => ()
              }
              i = i + 2
              continue
            }
            i = i + 1
            closed = true
            break
          }
          if b == b'\n' {
            line_no = line_no + 1
          }
          match fbuf {
            Some(fb) => fb.write_byte(b)
            None => ()
          }
          i = i + 1
        }
        if !closed {
          raise UnterminatedQuote(line=line_no, col=1)
        }
      } else {
        while i < n {
          let b = data[i]
          if b == dialect.delimiter || b == b'\r' || b == b'\n' {
            break
          }
          if b == dialect.quote {
            raise BareQuote(line=line_no, col=1)
          }
          match fbuf {
            Some(fb) => fb.write_byte(b)
            None => ()
          }
          i = i + 1
        }
      }
      match fbuf {
        Some(fb) => row_bufs[col] = fb.to_bytes()
        None => ()
      }
      col = col + 1
      if i >= n {
        break
      }
      if data[i] == dialect.delimiter {
        i = i + 1
        continue
      }
      if data[i] == b'\r' {
        i = i + 1
        if i < n && data[i] == b'\n' {
          i = i + 1
        }
      } else if data[i] == b'\n' {
        i = i + 1
      }
      line_no = line_no + 1
      break
    }
    if !(dialect.has_header && is_first_row) {
      let views : Array[BytesView] = Array(capacity=projection.cols.length())
      for c in projection.cols {
        match row_bufs.get(c) {
          Some(bytes) => views.push(bytes[:])
          None => views.push(b"")
        }
      }
      out.push(ByteRecord::from_fields(views[:], line=rec_line))
    }
    is_first_row = false
  }
  out
}
