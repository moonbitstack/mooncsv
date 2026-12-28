// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Statistical dialect detection result returned by `sniff`.
#derive(Eq, Debug)
pub(all) struct SniffReport {
  dialect : Dialect
  skip_rows : Int32
  confidence : Double
}

///|
pub impl Show for SniffReport with fn output(self, logger) {
  logger.write_string(
    "SniffReport(delim=\{self.dialect.delimiter}, skip_rows=\{self.skip_rows}, header=\{self.dialect.has_header}, confidence=\{self.confidence})",
  )
}

///|
fn has_utf8_bom(data : BytesView) -> Bool {
  data.length() >= 3 &&
  data[0] == b'\xef' &&
  data[1] == b'\xbb' &&
  data[2] == b'\xbf'
}

///|
fn split_sample_lines(data : BytesView, max_lines : Int32) -> Array[BytesView] {
  let out : Array[BytesView] = []
  let start0 = if has_utf8_bom(data) { 3 } else { 0 }
  let n = data.length()
  let mut line_start = start0
  let mut i = start0
  let mut in_quote = false
  while i < n && out.length() < max_lines {
    let b = data[i]
    if b == b'"' {
      in_quote = !in_quote
    } else if !in_quote && (b == b'\n' || b == b'\r') {
      let slice = data[line_start:i]
      if slice.length() > 0 {
        out.push(slice)
      }
      if b == b'\r' && i + 1 < n && data[i + 1] == b'\n' {
        i = i + 1
      }
      line_start = i + 1
    }
    i = i + 1
  }
  if line_start < n && out.length() < max_lines {
    let slice = data[line_start:n]
    if slice.length() > 0 {
      out.push(slice)
    }
  }
  out
}

///|
fn join_lines(lines : ArrayView[BytesView]) -> Bytes {
  let buf = Buffer(capacity=512)
  for line in lines {
    buf.write_bytesview(line)
    buf.write_byte(b'\n')
  }
  buf.to_bytes()
}

///|
fn count_delim_outside_quotes(
  line : BytesView,
  delim : Byte,
  quote : Byte,
) -> Int32 {
  let mut in_q = false
  let mut count = 0
  for i in 0..<line.length() {
    let b = line[i]
    if b == quote {
      in_q = !in_q
    } else if !in_q && b == delim {
      count = count + 1
    }
  }
  count
}

///|
fn modal_width(widths : Array[Int32]) -> (Int32, Int32) {
  let counts : Map[Int32, Int32] = Map([])
  let mut best_w = 0
  let mut best_c = 0
  for w in widths {
    let next = counts.get(w).unwrap_or(0) + 1
    counts[w] = next
    if next > best_c || (next == best_c && w > best_w) {
      best_w = w
      best_c = next
    }
  }
  (best_w, best_c)
}

///|
fn row_looks_header(rows : Array[StringRecord]) -> Bool {
  if rows.length() < 2 {
    return true
  }
  let first = rows[0]
  let mut first_str = 0
  let mut typed_cols = 0
  let cols = first.length()
  for c in 0..<cols {
    let fv = first.get(c).unwrap_or("")
    let fk = infer_column([fv][:])
    if fk == Str || fk == Empty {
      first_str = first_str + 1
    }
    let body : Array[String] = []
    for r in 1..<rows.length() {
      match rows[r].get(c) {
        Some(v) => body.push(v)
        None => ()
      }
    }
    let bk = infer_column(body[:])
    if bk == Int ||
      bk == Int64 ||
      bk == Float ||
      bk == Float64 ||
      bk == Bool ||
      bk == IsoDate ||
      bk == IsoTimestamp {
      typed_cols = typed_cols + 1
    }
  }
  if typed_cols > 0 && first_str == cols {
    return true
  }
  if typed_cols == 0 && first_str == cols {
    // Check if first row cells are shorter header-like tokens or distinct identifiers.
    let seen : Map[String, Bool] = Map([])
    let mut dup = false
    for f in first.fields() {
      if seen.get(f) is Some(_) {
        dup = true
      }
      seen[f] = true
    }
    return !dup && cols >= 2
  }
  false
}

///|
fn score_candidate(
  lines : ArrayView[BytesView],
  skip : Int32,
  delim : Byte,
  quote : Byte,
  bom : Bool,
) -> (Dialect, Double) {
  let sub = lines[skip:lines.length()]
  let widths : Array[Int32] = []
  let mut total_delims = 0
  for line in sub {
    let d = count_delim_outside_quotes(line, delim, quote)
    total_delims = total_delims + d
    widths.push(d + 1)
  }
  let (mode_w, mode_c) = modal_width(widths)
  if mode_w <= 1 || total_delims == 0 {
    let d = {
      ..Dialect::csv(),
      delimiter: delim,
      quote,
      bom,
      has_header: true,
    }
    return (d, 0.0)
  }
  let sample_bytes = join_lines(sub)
  let probe_dialect = {
    ..Dialect::csv(),
    delimiter: delim,
    quote,
    bom: false,
    has_header: false,
    flexible_arity: true,
  }
  let mut parsed_rows : Array[StringRecord] = []
  let mut parse_ok = true
  try {
    let (_, raw_rows) = parse_bytes(sample_bytes[:], dialect=probe_dialect)
    for r in raw_rows {
      if r.length() == mode_w {
        parsed_rows.push(r.to_string_record())
      }
    }
  } catch {
    _ => {
      parse_ok = false
      parsed_rows = []
    }
  }
  let ratio = mode_c.to_double() / sub.length().to_double()
  let width_bonus = (if mode_w > 16 { 16 } else { mode_w }).to_double() / 16.0
  let mut type_hits = 0
  if parsed_rows.length() >= 2 {
    for c in 0..<mode_w {
      let col : Array[String] = []
      for r in 1..<parsed_rows.length() {
        col.push(parsed_rows[r].get(c).unwrap_or(""))
      }
      let k = infer_column(col[:])
      if k != Empty && k != Str {
        type_hits = type_hits + 1
      }
    }
  }
  let type_ratio = if mode_w > 0 {
    type_hits.to_double() / mode_w.to_double()
  } else {
    0.0
  }
  let has_header = if parsed_rows.length() >= 2 {
    row_looks_header(parsed_rows)
  } else {
    true
  }
  let skip_penalty = skip.to_double() * 0.015
  let syntax_factor = if parse_ok { 1.0 } else { 0.35 }
  let raw_score = (0.55 * ratio + 0.25 * type_ratio + 0.20 * width_bonus) *
    syntax_factor -
    skip_penalty
  let clamped = if raw_score < 0.0 {
    0.0
  } else if raw_score > 1.0 {
    1.0
  } else {
    raw_score
  }
  let dialect = { ..Dialect::csv(), delimiter: delim, quote, bom, has_header, }
  (dialect, clamped)
}

///|
/// Automatically infer CSV/TSV delimiter, quote byte, header presence, UTF-8 BOM,
/// and leading preamble line count using pattern consistency and column-type scoring.
pub fn sniff(data : BytesView, candidates? : ArrayView[Byte]) -> SniffReport {
  let bom = has_utf8_bom(data)
  let default_cands : Array[Byte] = [b',', b'\t', b';', b'|']
  let cands = match candidates {
    Some(c) => if c.length() > 0 { c } else { default_cands[:] }
    None => default_cands[:]
  }
  let lines = split_sample_lines(data, 64)
  if lines.length() == 0 {
    return {
      dialect: { ..Dialect::csv(), bom, },
      skip_rows: 0,
      confidence: 0.0,
    }
  }
  let max_skip = (lines.length() - 1).min(8)
  let mut best_dialect = { ..Dialect::csv(), bom, }
  let mut best_skip = 0
  let mut best_score = -1.0
  for delim in cands {
    for skip in 0..<(max_skip + 1) {
      if lines.length() - skip < 2 && skip > 0 {
        continue
      }
      let (cand_d, cand_s) = score_candidate(lines[:], skip, delim, b'"', bom)
      if cand_s > best_score + 0.0001 {
        best_score = cand_s
        best_skip = skip
        best_dialect = cand_d
      }
    }
  }
  let conf = if best_score < 0.0 { 0.0 } else { best_score }
  { dialect: best_dialect, skip_rows: best_skip, confidence: conf, }
}
