// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// RFC 4180 CSV/TSV formatter with configurable `QuoteStyle` and record terminators.
pub struct Writer {
  priv dialect : Dialect
  priv buf : Buffer
}

///|
/// Construct a `Writer` validated against `dialect`.
pub fn Writer::new(dialect~ : Dialect = Dialect::csv()) -> Writer raise Refused {
  dialect.validate()
  { dialect, buf: Buffer(capacity=256), }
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
fn Writer::write_field_bytes(
  self : Writer,
  field : BytesView,
) -> Unit raise Refused {
  let hazardous = needs_quoting(field, self.dialect)
  match self.dialect.quote_style {
    Never =>
      if hazardous {
        raise InvalidDialect(
          "QuoteStyle::Never cannot emit field containing delimiter, quote, or newline",
        )
      } else {
        self.buf.write_bytesview(field)
        return
      }
    Necessary | NonNumeric | Always => ()
  }
  let quote_it = match self.dialect.quote_style {
    Always => true
    Necessary => hazardous
    NonNumeric => hazardous || !is_simple_ascii_number(field)
    Never => false
  }
  if !quote_it {
    self.buf.write_bytesview(field)
    return
  }
  self.buf.write_byte(self.dialect.quote)
  for i in 0..<field.length() {
    let b = field[i]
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
  for i, f in fields {
    if i > 0 {
      self.buf.write_byte(self.dialect.delimiter)
    }
    self.write_field_bytes(f)
  }
  self.write_terminator()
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
) -> String raise Refused {
  let w = Writer::new(dialect~)
  match headers {
    Some(h) => w.write_fields(h)
    None => ()
  }
  for row in rows {
    w.write_fields(row[:])
  }
  w.to_string()
}
