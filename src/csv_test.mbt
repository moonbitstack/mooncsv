// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "RFC 4180 parse, 1-byte chunking equivalence, and multiline quotes" {
  let payload = b"id,name,note\r\n1,\"Ada, Lovelace\",\"line1\r\n\"\"quoted\"\"\r\nline3\"\r\n2,Grace,ok\n"
  let (hdr_full, rows_full) = @mooncsv.parse_bytes(payload[:])
  let sr = @mooncsv.StreamReader::new()
  let rows_chunked : Array[@mooncsv.ByteRecord] = []
  for i in 0..<payload.length() {
    let emitted = sr.push(payload[i:i + 1])
    for r in emitted {
      rows_chunked.push(r)
    }
  }
  match sr.finish() {
    Some(last) => rows_chunked.push(last)
    None => ()
  }
  assert_eq(hdr_full, sr.headers())
  assert_eq(rows_chunked, rows_full)
  assert_eq(rows_full.length(), 2)

  let h_str = hdr_full.unwrap().to_string_record()
  let r0 = rows_full[0].to_string_record()
  assert_eq(r0.get_by_name(headers=h_str, "name"), Some("Ada, Lovelace"))
  assert_eq(
    r0.get_by_name(headers=h_str, "note"),
    Some("line1\r\n\"quoted\"\r\nline3"),
  )
}

///|
test "real-time Exceeded cutoff without waiting for delimiter or newline" {
  let d = {
    ..@mooncsv.Dialect::csv(),
    has_header: false,
    max_field_bytes: 5,
    max_record_bytes: 12,
    max_fields: 3,
  }
  let r1 = @mooncsv.StreamReader::new(dialect=d)
  try {
    let _ = r1.push(b"abcdef"[:])
    fail("expected Exceeded for field_bytes")
  } catch {
    @mooncsv.Exceeded(kind="field_bytes", limit=5, got=6) => ()
    e => fail("unexpected: \{e}")
  }

  let r2 = @mooncsv.StreamReader::new(dialect={
    ..d,
    max_field_bytes: 7,
    max_record_bytes: 7,
  })
  try {
    let _ = r2.push(b"1234,5678"[:])
    fail("expected Exceeded for record_bytes")
  } catch {
    @mooncsv.Exceeded(kind="record_bytes", limit=7, got=8) => ()
    e => fail("unexpected: \{e}")
  }

  let r3 = @mooncsv.StreamReader::new(dialect={ ..d, max_fields: 2, })
  try {
    let _ = r3.push(b"a,b,c\n"[:])
    fail("expected Exceeded for fields")
  } catch {
    @mooncsv.Exceeded(kind="fields", limit=2, got=3) => ()
    e => fail("unexpected: \{e}")
  }
}

///|
test "syntax, arity, and UTF-8 errors" {
  try {
    let _ = @mooncsv.parse_bytes(b"a,b\n1,\"unclosed"[:])
    fail("expected UnterminatedQuote")
  } catch {
    @mooncsv.UnterminatedQuote(_) => ()
    e => fail("unexpected: \{e}")
  }

  try {
    let _ = @mooncsv.parse_bytes(b"a,b\n1,foo\"bar\n"[:])
    fail("expected BareQuote")
  } catch {
    @mooncsv.BareQuote(_) => ()
    e => fail("unexpected: \{e}")
  }

  try {
    let _ = @mooncsv.parse_bytes(b"a,b\n1\n"[:])
    fail("expected ArityMismatch")
  } catch {
    @mooncsv.ArityMismatch(line=2, expected=2, got=1) => ()
    e => fail("unexpected: \{e}")
  }

  try {
    let _ = @mooncsv.parse_string("h\n\u{0}"[:], dialect={
      ..@mooncsv.Dialect::csv(),
      max_field_bytes: 20,
      max_record_bytes: 10,
    })
    fail("expected InvalidDialect")
  } catch {
    @mooncsv.InvalidDialect(_) => ()
    e => fail("unexpected: \{e}")
  }

  let (hdr_b, rows_b) = @mooncsv.parse_bytes(b"col\n\xff\xfe\n"[:])
  assert_true(hdr_b is Some(_))
  try {
    let _ = rows_b[0].to_string_record()
    fail("expected InvalidUtf8")
  } catch {
    @mooncsv.InvalidUtf8(line=2, field=0) => ()
    e => fail("unexpected: \{e}")
  }
}

///|
test "SourceReader streams across SegmentedSource in tiny chunks" {
  let src = @slice.SegmentedSource::of([
    b"k,v\n"[:],
    b"al"[:],
    b"pha,10\n"[:],
    b"be"[:],
    b"ta,\"20"[:],
    b",30\"\n"[:],
  ])
  let reader = @mooncsv.SourceReader::from_source(src, chunk_size=3)
  let h = reader.headers().unwrap()
  assert_eq(h.fields(), ["k", "v"][:])
  let r0 = reader.next_record().unwrap()
  assert_eq(r0.fields(), ["alpha", "10"][:])
  let r1 = reader.next_record().unwrap()
  assert_eq(r1.fields(), ["beta", "20,30"][:])
  assert_true(reader.next_record() is None)
}

///|
test "Writer, dumps, TSV, and @moonknob Dialect merge" {
  let base = @mooncsv.Dialect::csv()
  let merged = base.merge({
    ..@mooncsv.DialectPatch::empty(),
    delimiter: Some(b'\t'),
    terminator: Some(@mooncsv.CrLf),
    has_header: Some(false),
  })
  assert_eq(merged.delimiter, b'\t')
  let out = @mooncsv.dumps([["1", "x\ty"], ["2", "plain"]], dialect=merged)
  assert_eq(out, "1\t\"x\ty\"\r\n2\tplain\r\n")

  let non_num = @mooncsv.Writer::new(dialect={
    ..@mooncsv.Dialect::csv(),
    quote_style: NonNumeric,
  })
  non_num.write_fields(["42", "hello", "-3.14"][:])
  assert_eq(non_num.to_string(), "42,\"hello\",-3.14\n")

  let strict_never = @mooncsv.Writer::new(dialect={
    ..@mooncsv.Dialect::csv(),
    quote_style: Never,
  })
  try {
    strict_never.write_fields(["bad,comma"][:])
    fail("expected InvalidDialect for QuoteStyle::Never")
  } catch {
    @mooncsv.InvalidDialect(_) => ()
    e => fail("unexpected: \{e}")
  }
}

///|
test "pull reader drains complete rows before a later syntax error" {
  let data = b"a\nb\nc\"\nignored\n"
  for size in 1..<(data.length() + 1) {
    let reader = @mooncsv.SourceReader::from_source(
      @slice.BytesSource::of(data[:]),
      dialect={ ..@mooncsv.Dialect::csv(), has_header: false, },
      chunk_size=size,
    )
    assert_eq(reader.next_record().unwrap().fields(), ["a"][:])
    assert_eq(reader.next_record().unwrap().fields(), ["b"][:])
    try {
      let _ = reader.next_record()
      fail("expected the error after the two complete records")
    } catch {
      @mooncsv.BareQuote(line=3, col=2) => ()
      e => fail("unexpected: \{e}")
    }
    assert_true(reader.next_record() is None)
  }
}

///|
test "headers does not surface a later row's parse error" {
  let data = b"h\nx\""
  for size in 1..<(data.length() + 1) {
    let reader = @mooncsv.SourceReader::from_source(
      @slice.BytesSource::of(data[:]),
      chunk_size=size,
    )
    assert_eq(reader.headers().unwrap().fields(), ["h"][:])
    try {
      let _ = reader.next_byte_record()
      fail("expected a parse error on the first data row")
    } catch {
      @mooncsv.BareQuote(line=2, col=2) => ()
      e => fail("unexpected: \{e}")
    }
  }
}
