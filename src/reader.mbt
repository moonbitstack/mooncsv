// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Pull-based CSV/TSV reader streaming chunks from any `@slice.ByteSource`
/// with constant chunk-buffer memory. Complete records are returned before
/// a later CSV parse error, even if a single read contains both. A parse
/// error ends the stream.
struct SourceReader {
  source : &@slice.ByteSource
  mut offset : Int64
  chunk : @slice.MutByteSlice
  parser : StreamReader
  queue : Array[ByteRecord]
  mut qhead : Int32
  mut eof : Bool
  mut pending_error : Refused?
}

///|
/// Construct a pull reader over `source` reading blocks of `chunk_size` bytes.
pub fn SourceReader::from_source(
  source : &@slice.ByteSource,
  dialect~ : Dialect = Dialect::csv(),
  chunk_size~ : Int32 = 16384,
) -> SourceReader raise Refused {
  if chunk_size <= 0 {
    raise InvalidDialect("chunk_size must be positive")
  }
  let parser = StreamReader::new(dialect~)
  let chunk = @slice.MutByteSlice::alloc(chunk_size) catch {
    err => raise InvalidDialect("\{err}")
  }
  let sr : SourceReader = {
    source,
    offset: 0L,
    chunk,
    parser,
    queue: [],
    qhead: 0,
    eof: false,
    pending_error: None,
  }
  sr
}

///|
fn SourceReader::refill(
  self : SourceReader,
  for_header~ : Bool = false,
) -> Bool raise Refused {
  while self.qhead >= self.queue.length() && !self.eof {
    if for_header && self.parser.header_row is Some(_) {
      break
    }
    if self.pending_error is Some(err) {
      self.pending_error = None
      self.eof = true
      raise err
    }
    self.queue.clear()
    self.qhead = 0
    let got = self.source.read_at(self.offset, self.chunk) catch {
      err => raise InvalidDialect("byte source read failed: \{err}")
    }
    if got == 0 {
      self.eof = true
      match self.parser.finish() {
        Some(last) => self.queue.push(last)
        None => ()
      }
      break
    }
    self.offset = self.offset + got.to_int64()
    let slice_view = self.chunk.sub(0, end=got) catch {
      err => raise InvalidDialect("slice window failed: \{err}")
    }
    // A read may complete several rows before encountering malformed data.
    // Surface that error only after all earlier rows have been consumed.
    self.parser.push_into(slice_view.to_bytes()[:], self.queue) catch {
      err => self.pending_error = Some(err)
    }
  }
  self.qhead < self.queue.length()
}

///|
/// Read and decode the header record if configured, or `None` if input is empty or
/// `has_header` is false. A later row error is deferred to the record reads.
pub fn SourceReader::headers(
  self : SourceReader,
) -> StringRecord? raise Refused {
  if !self.parser.dialect.has_header {
    return None
  }
  if self.parser.header_row is None {
    let _ = self.refill(for_header=true)
  }
  match self.parser.headers() {
    Some(h) => Some(h.to_string_record())
    None => None
  }
}

///|
/// Pull the next packed `ByteRecord`, returning `None` at EOF.
pub fn SourceReader::next_byte_record(
  self : SourceReader,
) -> ByteRecord? raise Refused {
  if !self.refill() {
    return None
  }
  let rec = self.queue[self.qhead]
  self.qhead = self.qhead + 1
  Some(rec)
}

///|
/// Pull and UTF-8 decode the next `StringRecord`, returning `None` at EOF.
pub fn SourceReader::next_record(
  self : SourceReader,
) -> StringRecord? raise Refused {
  match self.next_byte_record() {
    Some(r) => Some(r.to_string_record())
    None => None
  }
}

///|
/// Populate reusable `out` cursor with the next record without reallocating `out`'s buffer.
/// Returns `true` when a record was loaded, or `false` at EOF.
pub fn SourceReader::read_flat(
  self : SourceReader,
  out : FlatRecord,
) -> Bool raise Refused {
  match self.next_byte_record() {
    Some(r) => {
      out.load_byte_record(r)
      true
    }
    None => false
  }
}

///|
/// Lazily iterate over all remaining records as `Result[StringRecord, Refused]`.
pub fn SourceReader::iter(
  self : SourceReader,
) -> Iter[Result[StringRecord, Refused]] {
  let mut done = false
  Iter(fn() {
    if done {
      return None
    }
    try {
      match self.next_record() {
        Some(r) => Some(Ok(r))
        None => {
          done = true
          None
        }
      }
    } catch {
      err => {
        done = true
        Some(Err(err))
      }
    }
  })
}

///|
/// Find the byte offset of a quote-safe record boundary at or after `offset`
/// within `source`, enabling parallel multi-core chunk scanning.
///
/// Scans at most `scan_limit` bytes from `offset`. Returns `source.length()` if
/// EOF is reached before the next newline outside quotes.
pub fn find_record_boundary(
  source : &@slice.ByteSource,
  offset : Int64,
  dialect~ : Dialect = Dialect::csv(),
  scan_limit~ : Int32 = 1048576,
) -> Int64 raise Refused {
  dialect.validate()
  let total = source.length()
  if offset <= 0L {
    return 0L
  }
  if offset >= total {
    return total
  }
  let buf_size = if scan_limit < 4096 { 4096 } else { 4096 }
  let scratch = @slice.MutByteSlice::alloc(buf_size) catch {
    err => raise InvalidDialect("\{err}")
  }
  // Probe backwards from `offset` if needed is expensive; scan forward counting
  // newline candidates outside quotes using a conservative pair-parity heuristic
  // that matches RFC 4180 single-line and multiline quoted records.
  let mut pos = offset
  let mut scanned = 0
  let mut in_quote = false
  let mut saw_cr = false
  while pos < total && scanned < scan_limit {
    let want = (scan_limit - scanned).min(buf_size)
    let window = if want == buf_size {
      scratch
    } else {
      @slice.MutByteSlice::alloc(want) catch {
        err => raise InvalidDialect("\{err}")
      }
    }
    let got = source.read_at(pos, window) catch {
      err => raise InvalidDialect("byte source read failed: \{err}")
    }
    if got <= 0 {
      return total
    }
    let bytes = window.to_bytes()
    for i in 0..<got {
      let b = bytes[i]
      if saw_cr {
        saw_cr = false
        if b == b'\n' {
          return pos + i.to_int64() + 1L
        }
        return pos + i.to_int64()
      }
      if b == dialect.quote {
        in_quote = !in_quote
      } else if !in_quote {
        if b == b'\n' {
          return pos + i.to_int64() + 1L
        } else if b == b'\r' {
          saw_cr = true
        }
      }
    }
    pos = pos + got.to_int64()
    scanned = scanned + got
  }
  if saw_cr {
    return pos
  }
  if pos >= total {
    total
  } else {
    pos
  }
}

///|
/// Parse all records from an in-memory byte slice, returning `(headers, rows)`.
pub fn parse_bytes(
  data : BytesView,
  dialect~ : Dialect = Dialect::csv(),
) -> (ByteRecord?, Array[ByteRecord]) raise Refused {
  let r = StreamReader::new(dialect~)
  let rows = r.push(data)
  match r.finish() {
    Some(tail) => rows.push(tail)
    None => ()
  }
  (r.headers(), rows)
}

///|
/// Parse and UTF-8 decode all records from `text`, returning `(headers, rows)`.
pub fn parse_string(
  text : StringView,
  dialect~ : Dialect = Dialect::csv(),
) -> (StringRecord?, Array[StringRecord]) raise Refused {
  let raw = @utf8.encode(text)
  let (hdr, raw_rows) = parse_bytes(raw[:], dialect~)
  let hdr_str = match hdr {
    Some(h) => Some(h.to_string_record())
    None => None
  }
  let rows : Array[StringRecord] = []
  for row in raw_rows {
    rows.push(row.to_string_record())
  }
  (hdr_str, rows)
}
