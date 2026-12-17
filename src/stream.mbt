// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv enum ParseState {
  StartRecord
  StartField
  InUnquoted
  InQuoted
  AfterQuote
  AfterClosingQuote
  InEscape(Bool)
  InComment
  SkipLf
}

///|
/// Chunk-safe push finite-state CSV/TSV parser enforcing field and record memory caps
/// before buffering each incoming byte.
pub struct StreamReader {
  priv dialect : Dialect
  priv mut state : ParseState
  priv mut line_no : Int32
  priv mut col_no : Int32
  priv mut record_start_line : Int32
  priv mut header_row : ByteRecord?
  priv mut expected_arity : Int32?
  priv mut buf : Buffer
  priv ends : Array[Int32]
  priv mut field_start : Int32
  priv mut rec_bytes : Int32
}

///|
/// Create a new streaming CSV parser configured by `dialect`.
pub fn StreamReader::new(
  dialect~ : Dialect = Dialect::csv(),
) -> StreamReader raise Refused {
  dialect.validate()
  {
    dialect,
    state: StartRecord,
    line_no: 1,
    col_no: 1,
    record_start_line: 1,
    header_row: None,
    expected_arity: None,
    buf: Buffer(capacity=256),
    ends: [],
    field_start: 0,
    rec_bytes: 0,
  }
}

///|
/// Captured header row when `dialect.has_header` is true and row 1 has completed.
pub fn StreamReader::headers(self : StreamReader) -> ByteRecord? {
  self.header_row
}

///|
/// Current 1-based input line number.
pub fn StreamReader::line(self : StreamReader) -> Int32 {
  self.line_no
}

///|
fn is_ws(b : Byte) -> Bool {
  b == b' ' || b == b'\t'
}

///|
fn StreamReader::push_byte_bounded(
  self : StreamReader,
  b : Byte,
) -> Unit raise Refused {
  let next_field_len = self.buf.length() - self.field_start + 1
  if next_field_len > self.dialect.max_field_bytes {
    raise Exceeded(
      kind="field_bytes",
      limit=self.dialect.max_field_bytes,
      got=next_field_len,
    )
  }
  let next_rec_bytes = self.rec_bytes + 1
  if next_rec_bytes > self.dialect.max_record_bytes {
    raise Exceeded(
      kind="record_bytes",
      limit=self.dialect.max_record_bytes,
      got=next_rec_bytes,
    )
  }
  self.rec_bytes = next_rec_bytes
  self.buf.write_byte(b)
}

///|
fn StreamReader::start_new_field_check(
  self : StreamReader,
) -> Unit raise Refused {
  let next_count = self.ends.length() + 1
  if next_count > self.dialect.max_fields {
    raise Exceeded(kind="fields", limit=self.dialect.max_fields, got=next_count)
  }
}

///|
fn StreamReader::close_field(
  self : StreamReader,
  trim_end : Bool,
) -> Unit raise Refused {
  self.start_new_field_check()
  let end_pos = self.buf.length()
  if trim_end && end_pos > self.field_start {
    let raw = self.buf.contents()
    let mut trimmed_end = end_pos
    while trimmed_end > self.field_start && is_ws(raw[trimmed_end - 1]) {
      trimmed_end = trimmed_end - 1
    }
    if trimmed_end != end_pos {
      // Rewrite buffer without trailing unquoted whitespace of the current field.
      let next_buf = Buffer(capacity=trimmed_end)
      next_buf.write_bytesview(raw[0:trimmed_end])
      self.buf = next_buf
    }
  }
  let final_end = self.buf.length()
  self.ends.push(final_end)
  self.field_start = final_end
}

///|
fn StreamReader::emit_record(
  self : StreamReader,
  out : Array[ByteRecord],
) -> Unit raise Refused {
  let arity = self.ends.length()
  let rec : ByteRecord = {
    payload: self.buf.to_bytes(),
    ends: self.ends.copy(),
    line_no: self.record_start_line,
  }
  self.buf = Buffer(capacity=256)
  self.ends.clear()
  self.field_start = 0
  self.rec_bytes = 0
  match self.expected_arity {
    None => self.expected_arity = Some(arity)
    Some(exp) =>
      if !self.dialect.flexible_arity && arity != exp {
        raise ArityMismatch(line=rec.line_no, expected=exp, got=arity)
      }
  }
  if self.dialect.has_header && self.header_row is None {
    self.header_row = Some(rec)
  } else {
    out.push(rec)
  }
}

///|
/// Feed an arbitrary slice of bytes (even 1 byte at a time) and return any completed
/// `ByteRecord` rows.
pub fn StreamReader::push(
  self : StreamReader,
  chunk : BytesView,
) -> Array[ByteRecord] raise Refused {
  let out : Array[ByteRecord] = []
  self.push_into(chunk, out)
  out
}

///|
/// Append immediately so a pull reader can deliver complete records even
/// if a later byte in this same read is invalid.
fn StreamReader::push_into(
  self : StreamReader,
  chunk : BytesView,
  out : Array[ByteRecord],
) -> Unit raise Refused {
  let len = chunk.length()
  let mut idx = 0
  while idx < len {
    let b = chunk[idx]
    let mut reprocess = false
    match self.state {
      SkipLf =>
        if b == b'\n' {
          self.line_no = self.line_no + 1
          self.col_no = 1
          self.state = StartRecord
        } else {
          self.line_no = self.line_no + 1
          self.col_no = 1
          self.state = StartRecord
          reprocess = true
        }
      InComment =>
        if b == b'\r' {
          self.state = SkipLf
        } else if b == b'\n' {
          self.line_no = self.line_no + 1
          self.col_no = 1
          self.state = StartRecord
        }
      StartRecord => {
        self.record_start_line = self.line_no
        if b == b'\r' {
          self.state = SkipLf
        } else if b == b'\n' {
          self.line_no = self.line_no + 1
          self.col_no = 1
        } else {
          match self.dialect.comment {
            Some(c) if b == c => self.state = InComment
            _ => {
              self.start_new_field_check()
              self.state = StartField
              reprocess = true
            }
          }
        }
      }
      StartField =>
        if self.dialect.trim_whitespace &&
          is_ws(b) &&
          b != self.dialect.delimiter {
          ()
        } else if b == self.dialect.quote {
          self.state = InQuoted
        } else if b == self.dialect.delimiter {
          self.close_field(false)
          self.start_new_field_check()
          self.state = StartField
        } else if b == b'\r' {
          self.close_field(false)
          self.emit_record(out)
          self.state = SkipLf
        } else if b == b'\n' {
          self.close_field(false)
          self.emit_record(out)
          self.line_no = self.line_no + 1
          self.col_no = 0
          self.state = StartRecord
        } else {
          match self.dialect.escape {
            Some(esc) if b == esc => self.state = InEscape(false)
            _ => {
              self.push_byte_bounded(b)
              self.state = InUnquoted
            }
          }
        }
      InUnquoted =>
        match self.dialect.escape {
          Some(esc) if b == esc => self.state = InEscape(false)
          _ =>
            if b == self.dialect.quote {
              raise BareQuote(line=self.line_no, col=self.col_no)
            } else if b == self.dialect.delimiter {
              self.close_field(self.dialect.trim_whitespace)
              self.start_new_field_check()
              self.state = StartField
            } else if b == b'\r' {
              self.close_field(self.dialect.trim_whitespace)
              self.emit_record(out)
              self.state = SkipLf
            } else if b == b'\n' {
              self.close_field(self.dialect.trim_whitespace)
              self.emit_record(out)
              self.line_no = self.line_no + 1
              self.col_no = 0
              self.state = StartRecord
            } else {
              self.push_byte_bounded(b)
            }
        }
      InQuoted => {
        let handled_escape = match self.dialect.escape {
          Some(esc) if b == esc &&
            !(esc == self.dialect.quote && self.dialect.double_quote) => {
            self.state = InEscape(true)
            true
          }
          _ => false
        }
        if !handled_escape {
          if b == self.dialect.quote {
            self.state = if self.dialect.double_quote {
              AfterQuote
            } else {
              AfterClosingQuote
            }
          } else {
            self.push_byte_bounded(b)
            if b == b'\n' {
              self.line_no = self.line_no + 1
              self.col_no = 0
            }
          }
        }
      }
      AfterQuote =>
        if b == self.dialect.quote {
          self.push_byte_bounded(b)
          self.state = InQuoted
        } else if b == self.dialect.delimiter {
          self.close_field(false)
          self.start_new_field_check()
          self.state = StartField
        } else if b == b'\r' {
          self.close_field(false)
          self.emit_record(out)
          self.state = SkipLf
        } else if b == b'\n' {
          self.close_field(false)
          self.emit_record(out)
          self.line_no = self.line_no + 1
          self.col_no = 0
          self.state = StartRecord
        } else if self.dialect.trim_whitespace && is_ws(b) {
          self.state = AfterClosingQuote
        } else {
          raise BareQuote(line=self.line_no, col=self.col_no)
        }
      AfterClosingQuote =>
        if b == self.dialect.delimiter {
          self.close_field(false)
          self.start_new_field_check()
          self.state = StartField
        } else if b == b'\r' {
          self.close_field(false)
          self.emit_record(out)
          self.state = SkipLf
        } else if b == b'\n' {
          self.close_field(false)
          self.emit_record(out)
          self.line_no = self.line_no + 1
          self.col_no = 0
          self.state = StartRecord
        } else if self.dialect.trim_whitespace && is_ws(b) {
          ()
        } else {
          raise BareQuote(line=self.line_no, col=self.col_no)
        }
      InEscape(quoted) => {
        self.push_byte_bounded(b)
        if b == b'\n' {
          self.line_no = self.line_no + 1
          self.col_no = 0
        }
        self.state = if quoted { InQuoted } else { InUnquoted }
      }
    }
    if !reprocess {
      idx = idx + 1
      self.col_no = self.col_no + 1
    }
  }
}

///|
/// Signal EOF to the streaming parser and flush any trailing record.
pub fn StreamReader::finish(self : StreamReader) -> ByteRecord? raise Refused {
  match self.state {
    InQuoted | InEscape(_) =>
      raise UnterminatedQuote(line=self.line_no, col=self.col_no)
    StartRecord | SkipLf | InComment => {
      self.state = StartRecord
      None
    }
    StartField | AfterQuote | AfterClosingQuote => {
      self.close_field(false)
      let out : Array[ByteRecord] = []
      self.emit_record(out)
      self.state = StartRecord
      if out.length() > 0 {
        Some(out[0])
      } else {
        None
      }
    }
    InUnquoted => {
      self.close_field(self.dialect.trim_whitespace)
      let out : Array[ByteRecord] = []
      self.emit_record(out)
      self.state = StartRecord
      if out.length() > 0 {
        Some(out[0])
      } else {
        None
      }
    }
  }
}
