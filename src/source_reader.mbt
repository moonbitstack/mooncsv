// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Pull-based CSV/TSV reader streaming chunks from any `@slice.ByteSource`
/// with constant chunk-buffer memory. Complete records are returned before
/// a later CSV parse error, even if a single read contains both. A parse
/// error ends the stream.
pub struct SourceReader {
  priv source : &@slice.ByteSource
  priv mut offset : Int64
  priv chunk : @slice.MutByteSlice
  priv parser : StreamReader
  priv queue : Array[ByteRecord]
  priv mut qhead : Int32
  priv mut eof : Bool
  priv mut pending_error : Refused?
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
