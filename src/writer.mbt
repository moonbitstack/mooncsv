// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Open streaming sink receiving formatted CSV/TSV byte chunks without buffering an entire file.
pub(open) trait ByteSink {
  fn write_chunk(Self, BytesView) -> Unit raise Refused
}

///|
/// RFC 4180 CSV/TSV formatter with configurable `QuoteStyle`, record terminators,
/// optional UTF-8 BOM emission, and OWASP formula DDE injection neutralization.
struct Writer {
  dialect : Dialect
  mut buf : Buffer
  sanitize_formulas : Bool
  mut bom_written : Bool
}

///|
/// Construct a `Writer` validated against `dialect`.
///
/// When `sanitize_formulas` is `true`, fields starting with `=`, `+`, `-`, `@`,
/// `\t`, or `\r` (excluding plain numeric literals for `-`/`+`) are prefixed with
/// a leading single quote `'` to prevent spreadsheet formula injection.
pub fn Writer::new(
  dialect~ : Dialect = Dialect::csv(),
  sanitize_formulas~ : Bool = false,
) -> Writer raise Refused {
  dialect.validate()
  { dialect, buf: Buffer(capacity=256), sanitize_formulas, bom_written: false, }
}

///|
fn is_simple_ascii_number(bytes : BytesView) -> Bool {
  let len = bytes.length()
  if len == 0 {
    return false
  }
  let mut i = 0
  if bytes[0] == b'-' || bytes[0] == b'+' {
    i = 1
    if i >= len {
      return false
    }
  }
  let mut has_digit = false
  let mut seen_dot = false
  while i < len {
    let b = bytes[i]
    if b >= b'0' && b <= b'9' {
      has_digit = true
    } else if b == b'.' && !seen_dot {
      seen_dot = true
    } else {
      return false
    }
    i = i + 1
  }
  has_digit
}

///|
fn needs_quoting(field : BytesView, dialect : Dialect) -> Bool {
  for i in 0..<field.length() {
    let b = field[i]
    if b == dialect.delimiter || b == dialect.quote || b == b'\r' || b == b'\n' {
      return true
    }
  }
  match dialect.comment {
    Some(c) => field.length() > 0 && field[0] == c
    None => false
  }
}

///|
fn is_formula_hazard(field : BytesView) -> Bool {
  if field.length() == 0 {
    return false
  }
  let b0 = field[0]
  if b0 == b'=' || b0 == b'@' || b0 == b'\t' || b0 == b'\r' {
    return true
  }
  if b0 == b'+' || b0 == b'-' {
    return !is_simple_ascii_number(field)
  }
  false
}

///|
fn Writer::ensure_bom(self : Writer) -> Unit {
  if self.dialect.bom && !self.bom_written {
    self.buf.write_bytesview(b"\xef\xbb\xbf"[:])
    self.bom_written = true
  }
}

///|
fn Writer::write_field_bytes(
  self : Writer,
  field : BytesView,
) -> Unit raise Refused {
  let payload : BytesView = if self.sanitize_formulas &&
    is_formula_hazard(field) {
    let prefixed = Buffer(capacity=field.length() + 1)
    prefixed.write_byte(b'\'')
    prefixed.write_bytesview(field)
    prefixed.to_bytes()[:]
  } else {
    field
  }
  let hazardous = needs_quoting(payload, self.dialect)
  match self.dialect.quote_style {
    Never =>
      if hazardous {
        raise InvalidDialect(
          "QuoteStyle::Never cannot emit field containing delimiter, quote, or newline",
        )
      } else {
        self.buf.write_bytesview(payload)
        return
      }
    Necessary | NonNumeric | Always => ()
  }
  let quote_it = match self.dialect.quote_style {
    Always => true
    Necessary => hazardous
    NonNumeric => hazardous || !is_simple_ascii_number(payload)
    Never => false
  }
  if !quote_it {
    self.buf.write_bytesview(payload)
    return
  }
  self.buf.write_byte(self.dialect.quote)
  for i in 0..<payload.length() {
    let b = payload[i]
    if b == self.dialect.quote {
      if self.dialect.double_quote {
        self.buf.write_byte(self.dialect.quote)
        self.buf.write_byte(self.dialect.quote)
      } else {
        match self.dialect.escape {
          Some(esc) => {
            self.buf.write_byte(esc)
            self.buf.write_byte(b)
          }
          None =>
            raise InvalidDialect(
              "cannot escape quote when double_quote=false and escape=None",
            )
        }
      }
    } else {
      self.buf.write_byte(b)
    }
  }
  self.buf.write_byte(self.dialect.quote)
}

///|
fn Writer::write_terminator(self : Writer) -> Unit {
  match self.dialect.terminator {
    Lf => self.buf.write_byte(b'\n')
    CrLf => self.buf.write_bytesview(b"\r\n"[:])
  }
}

///|
/// Write one record of raw byte fields.
pub fn Writer::write_bytes_fields(
  self : Writer,
  fields : ArrayView[BytesView],
) -> Unit raise Refused {
  self.ensure_bom()
  for i, f in fields {
    if i > 0 {
      self.buf.write_byte(self.dialect.delimiter)
    }
    self.write_field_bytes(f)
  }
  self.write_terminator()
}

///|
/// Drain buffered output bytes as an owned chunk and reset the internal buffer.
pub fn Writer::take_chunk(self : Writer) -> Bytes {
  let out = self.buf.to_bytes()
  self.buf = Buffer(capacity=256)
  out
}

///|
/// Flush currently buffered bytes to `sink` and reset the internal buffer.
pub fn Writer::flush_to(self : Writer, sink : &ByteSink) -> Unit raise Refused {
  if self.buf.length() == 0 {
    return
  }
  let chunk = self.take_chunk()
  sink.write_chunk(chunk[:])
}

///|
/// Write one record of UTF-8 string fields.
pub fn Writer::write_fields(
  self : Writer,
  fields : ArrayView[String],
) -> Unit raise Refused {
  let views : Array[BytesView] = []
  for f in fields {
    views.push(@utf8.encode(f)[:])
  }
  self.write_bytes_fields(views[:])
}

///|
/// Serialize accumulated output as immutable `Bytes`.
pub fn Writer::to_bytes(self : Writer) -> Bytes {
  self.buf.to_bytes()
}

///|
/// Decode accumulated UTF-8 CSV output into a `String`.
pub fn Writer::to_string(self : Writer) -> String raise Refused {
  @utf8.decode(self.buf.to_bytes()[:]) catch {
    _ => raise InvalidUtf8(line=0, field=0)
  }
}

///|
/// Encode rows (and optional headers) into a CSV/TSV `String`.
pub fn dumps(
  rows : ArrayView[Array[String]],
  headers? : ArrayView[String],
  dialect~ : Dialect = Dialect::csv(),
  sanitize_formulas~ : Bool = false,
) -> String raise Refused {
  let w = Writer::new(dialect~, sanitize_formulas~)
  match headers {
    Some(h) => w.write_fields(h)
    None => ()
  }
  for row in rows {
    w.write_fields(row[:])
  }
  w.to_string()
}
