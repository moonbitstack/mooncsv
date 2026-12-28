// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Strategy for records whose field count differs from the expected table width.
#derive(Eq, Debug)
pub(all) enum RaggedPolicy {
  Strict // Reject mismatched widths with `ArityMismatch`.
  PadEmpty // Pad short rows with empty fields.
  Truncate // Drop extra trailing fields beyond the expected width.
  CollectRest // Join extra trailing fields with the delimiter into the last column.
}

///|
/// Metadata captured for a malformed row routed to `OnBadRow::Quarantine`.
#derive(Eq, Debug)
pub(all) struct BadRow {
  line : Int32
  raw : String
  reason : String
}

///|
pub impl Show for BadRow with fn output(self, logger) {
  logger.write_string("BadRow(line=\{self.line}, reason=\"\{self.reason}\")")
}

///|
/// Error recovery action when a row fails parsing, UTF-8 decoding, or arity checks.
pub(all) enum OnBadRow {
  Fail
  Skip
  Quarantine(Array[BadRow])
}

///|
/// Governance policy controlling preamble skipping, ragged row handling, and bad-row isolation.
pub(all) struct ParsePolicy {
  skip_rows : Int32
  ragged : RaggedPolicy
  on_bad_row : OnBadRow
}

///|
/// Strict RFC 4180 policy failing on the first malformed or ragged row.
pub fn ParsePolicy::strict(skip_rows~ : Int32 = 0) -> ParsePolicy {
  { skip_rows, ragged: Strict, on_bad_row: Fail, }
}

///|
/// Permissive ingestion policy normalizing ragged rows and optionally skipping or quarantining bad rows.
pub fn ParsePolicy::permissive(
  skip_rows~ : Int32 = 0,
  ragged~ : RaggedPolicy = PadEmpty,
  on_bad_row~ : OnBadRow = Skip,
) -> ParsePolicy {
  { skip_rows, ragged, on_bad_row, }
}

///|
fn split_physical_records(
  data : BytesView,
  bom : Bool,
) -> Array[(Int32, BytesView)] {
  let out : Array[(Int32, BytesView)] = []
  let start0 = if bom &&
    data.length() >= 3 &&
    data[0] == b'\xef' &&
    data[1] == b'\xbb' &&
    data[2] == b'\xbf' {
    3
  } else {
    0
  }
  let n = data.length()
  let mut i = start0
  let mut line_no = 1
  let mut rec_start = start0
  while i < n {
    let b = data[i]
    if b == b'\r' {
      out.push((line_no, data[rec_start:i]))
      if i + 1 < n && data[i + 1] == b'\n' {
        i = i + 1
      }
      line_no = line_no + 1
      rec_start = i + 1
    } else if b == b'\n' {
      out.push((line_no, data[rec_start:i]))
      line_no = line_no + 1
      rec_start = i + 1
    }
    i = i + 1
  }
  if rec_start < n {
    out.push((line_no, data[rec_start:n]))
  }
  out
}

///|
fn normalize_ragged(
  rec : ByteRecord,
  expected : Int32,
  policy : RaggedPolicy,
  delim : Byte,
) -> ByteRecord raise Refused {
  let got = rec.length()
  if got == expected {
    return rec
  }
  match policy {
    Strict => raise ArityMismatch(line=rec.line_no, expected~, got~)
    PadEmpty =>
      if got < expected {
        let fields : Array[BytesView] = []
        for i in 0..<got {
          fields.push(rec.get(i).unwrap_or(b""))
        }
        for _ in got..<expected {
          fields.push(b"")
        }
        ByteRecord::from_fields(fields[:], line=rec.line_no)
      } else {
        rec
      }
    Truncate =>
      if got > expected {
        let fields : Array[BytesView] = []
        for i in 0..<expected {
          fields.push(rec.get(i).unwrap_or(b""))
        }
        ByteRecord::from_fields(fields[:], line=rec.line_no)
      } else {
        rec
      }
    CollectRest =>
      if got > expected && expected > 0 {
        let fields : Array[BytesView] = []
        for i in 0..<(expected - 1) {
          fields.push(rec.get(i).unwrap_or(b""))
        }
        let rest = Buffer(capacity=64)
        for i in (expected - 1)..<got {
          if i > expected - 1 {
            rest.write_byte(delim)
          }
          rest.write_bytesview(rec.get(i).unwrap_or(b""))
        }
        fields.push(rest.to_bytes()[:])
        ByteRecord::from_fields(fields[:], line=rec.line_no)
      } else {
        rec
      }
  }
}

///|
fn handle_bad(
  on_bad : OnBadRow,
  line : Int32,
  raw : BytesView,
  err : Refused,
) -> Unit raise Refused {
  match on_bad {
    Fail => raise err
    Skip => ()
    Quarantine(bag) => {
      let txt = @utf8.decode_lossy(raw)
      bag.push({ line, raw: txt, reason: "\{err}", })
    }
  }
}

///|
/// Parse CSV/TSV bytes applying `policy` preamble skipping, ragged width normalization,
/// and bad-row skipping or quarantine collection.
pub fn parse_bytes_policy(
  data : BytesView,
  dialect~ : Dialect = Dialect::csv(),
  policy~ : ParsePolicy = ParsePolicy::strict(),
) -> (ByteRecord?, Array[ByteRecord]) raise Refused {
  dialect.validate()
  let phys = split_physical_records(data, dialect.bom)
  let start = if policy.skip_rows < 0 { 0 } else { policy.skip_rows }
  let line_dialect = {
    ..dialect,
    bom: false,
    has_header: false,
    flexible_arity: true,
  }
  let mut header : ByteRecord? = None
  let mut expected : Int32? = None
  let rows : Array[ByteRecord] = []
  let mut i = start
  while i < phys.length() {
    let (line_no, raw) = phys[i]
    i = i + 1
    if raw.length() == 0 && dialect.skip_blank_lines {
      continue
    }
    match dialect.comment {
      Some(c) if raw.length() > 0 && raw[0] == c => continue
      _ => ()
    }
    // Re-join following physical lines if this line contains an unterminated quote
    // only in strict mode; in Skip/Quarantine mode isolate bad quoted lines directly.
    let mut rec_opt : ByteRecord? = None
    try {
      let (_, parsed) = parse_bytes(raw, dialect=line_dialect)
      if parsed.length() > 0 {
        let p = parsed[0]
        rec_opt = Some({ ..p, line_no, })
      }
    } catch {
      err =>
        match err {
          UnterminatedQuote(..) => {
            let merged = Buffer(capacity=raw.length() + 16)
            merged.write_bytesview(raw)
            let mut j = i
            let mut closed = false
            while j < phys.length() {
              merged.write_byte(b'\n')
              merged.write_bytesview(phys[j].1)
              j = j + 1
              try {
                let (_, parsed2) = parse_bytes(
                  merged.to_bytes()[:],
                  dialect=line_dialect,
                )
                if parsed2.length() > 0 {
                  rec_opt = Some({ ..parsed2[0], line_no, })
                  i = j
                  closed = true
                  break
                }
              } catch {
                UnterminatedQuote(..) => ()
                other => {
                  handle_bad(policy.on_bad_row, line_no, raw, other)
                  closed = true
                  break
                }
              }
            }
            if !closed {
              handle_bad(
                policy.on_bad_row,
                line_no,
                raw,
                UnterminatedQuote(line=line_no, col=raw.length() + 1),
              )
            }
          }
          other => handle_bad(policy.on_bad_row, line_no, raw, other)
        }
    }
    match rec_opt {
      None => ()
      Some(rec) =>
        if dialect.has_header && header is None {
          header = Some(rec)
          expected = Some(rec.length())
        } else {
          let exp = match expected {
            Some(e) => e
            None => {
              expected = Some(rec.length())
              rec.length()
            }
          }
          try {
            let normalized = normalize_ragged(
              rec,
              exp,
              policy.ragged,
              dialect.delimiter,
            )
            rows.push(normalized)
          } catch {
            err => handle_bad(policy.on_bad_row, line_no, raw, err)
          }
        }
    }
  }
  (header, rows)
}

///|
/// Parse CSV/TSV text applying `policy` preamble skipping, ragged row handling,
/// and bad-row isolation.
pub fn parse_policy(
  text : StringView,
  dialect~ : Dialect = Dialect::csv(),
  policy~ : ParsePolicy = ParsePolicy::strict(),
) -> (StringRecord?, Array[StringRecord]) raise Refused {
  let raw = @utf8.encode(text)
  let (hdr, raw_rows) = parse_bytes_policy(raw[:], dialect~, policy~)
  let h_str = match hdr {
    Some(h) => Some(h.to_string_record())
    None => None
  }
  let rows : Array[StringRecord] = []
  for r in raw_rows {
    rows.push(r.to_string_record()) catch {
      err => handle_bad(policy.on_bad_row, r.line(), r.payload[:], err)
    }
  }
  (h_str, rows)
}
