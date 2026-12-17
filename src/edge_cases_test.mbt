// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "comments, trimming, blank lines, and CRLF keep line numbers" {
  let dialect = {
    ..@mooncsv.Dialect::csv(),
    comment: Some(b'#'),
    trim_whitespace: true,
  }
  let text = "# note\nname, city\n\n Ada ,  \"New York\"  \n# tail\nGrace,London\n"
  let (header, rows) = @mooncsv.parse_string(text, dialect~)
  assert_eq(header.unwrap().fields(), ["name", "city"][:])
  assert_eq(rows.length(), 2)
  assert_eq(rows[0].fields(), ["Ada", "New York"][:])
  assert_eq(rows[0].line(), 4)
  assert_eq(rows[1].fields(), ["Grace", "London"][:])
  assert_eq(rows[1].line(), 6)
}

///|
test "Unix escape dialect reads escaped quotes and delimiters with ragged rows" {
  let dialect = {
    ..@mooncsv.Dialect::csv(),
    escape: Some(b'\\'),
    flexible_arity: true,
  }
  let text = "a,b\n\"x\\\"y\",c\\,d\nextra\n"
  let (header, rows) = @mooncsv.parse_string(text, dialect~)
  assert_eq(header.unwrap().fields(), ["a", "b"][:])
  assert_eq(rows.length(), 2)
  assert_eq(rows[0].fields(), ["x\"y", "c,d"][:])
  assert_eq(rows[1].fields(), ["extra"][:])
}

///|
test "empty input and blank lines produce no records" {
  let (header, rows) = @mooncsv.parse_string("")
  assert_true(header is None)
  assert_eq(rows.length(), 0)
  let (blank_header, blank_rows) = @mooncsv.parse_string("\n\r\n")
  assert_true(blank_header is None)
  assert_eq(blank_rows.length(), 0)
  let r = @mooncsv.StreamReader::new(dialect={
    ..@mooncsv.Dialect::csv(),
    has_header: false,
  })
  assert_true(r.finish() is None)
}

///|
test "StreamReader finish flushes a trailing field without a newline" {
  let r = @mooncsv.StreamReader::new(dialect={
    ..@mooncsv.Dialect::csv(),
    has_header: false,
  })
  let first = r.push(b"a,b"[:])
  assert_eq(first.length(), 0)
  let second = r.push(b",c"[:])
  assert_eq(second.length(), 0)
  let tail = r.finish().unwrap()
  assert_eq(tail.line(), 1)
  assert_eq(tail.to_string_record().fields(), ["a", "b", "c"][:])
  assert_true(r.finish() is None)
}

///|
test "Writer honours Always quoting, CRLF, comment prefixes, and escapes" {
  let always = @mooncsv.Writer::new(dialect={
    ..@mooncsv.Dialect::excel(),
    quote_style: @mooncsv.Always,
  })
  always.write_fields(["a", "b\"c"][:])
  assert_eq(always.to_string(), "\"a\",\"b\"\"c\"\r\n")

  let commented = @mooncsv.Writer::new(dialect={
    ..@mooncsv.Dialect::csv(),
    comment: Some(b'#'),
  })
  commented.write_fields(["#lead", "ok"][:])
  assert_eq(commented.to_string(), "\"#lead\",ok\n")

  let escaped = @mooncsv.Writer::new(dialect={
    ..@mooncsv.Dialect::csv(),
    escape: Some(b'\\'),
    double_quote: false,
  })
  escaped.write_fields(["a\"b"][:])
  assert_eq(escaped.to_string(), "\"a\\\"b\"\n")

  let unescaped = @mooncsv.Writer::new(dialect={
    ..@mooncsv.Dialect::csv(),
    double_quote: false,
  })
  try {
    unescaped.write_fields(["a\"b"][:])
    fail("expected InvalidDialect when a quote cannot be escaped")
  } catch {
    @mooncsv.InvalidDialect(_) => ()
    err => fail("unexpected error: \{err}")
  }
}

///|
test "Dialect validate rejects conflicting bytes and impossible caps" {
  let base = @mooncsv.Dialect::csv()
  let bad : Array[@mooncsv.Dialect] = [
    { ..base, delimiter: b'\n', },
    { ..base, quote: b'\r', },
    { ..base, quote: b',', },
    { ..base, comment: Some(b','), },
    { ..base, comment: Some(b'\n'), },
    { ..base, escape: Some(b','), },
    { ..base, max_field_bytes: 0, },
    { ..base, max_record_bytes: 0, },
    { ..base, max_fields: 0, },
    { ..base, max_field_bytes: 100, max_record_bytes: 50, },
  ]
  for dialect in bad {
    try {
      dialect.validate()
      fail("expected InvalidDialect")
    } catch {
      @mooncsv.InvalidDialect(_) => ()
      err => fail("unexpected error: \{err}")
    }
  }
  try {
    let _ = base.merge({
      ..@mooncsv.DialectPatch::empty(),
      delimiter: Some(b'\n'),
    })
    fail("expected InvalidDialect from merge validation")
  } catch {
    @mooncsv.InvalidDialect(_) => ()
    err => fail("unexpected error: \{err}")
  }
}

///|
test "ByteRecord and StringRecord views, copies, and bounds" {
  let record = @mooncsv.ByteRecord::from_fields([b"hi"[:], b""[:]], line=7)
  assert_eq(record.line(), 7)
  assert_eq(record.length(), 2)
  assert_true(!record.is_empty())
  assert_eq(record.get(0), Some(b"hi"[:]))
  assert_eq(record.get(1), Some(b""[:]))
  assert_true(record.get(2) is None)
  assert_true(record.get(-1) is None)
  assert_eq(record.to_array().length(), 2)
  assert_eq(record.to_string_record().fields(), ["hi", ""][:])

  let no_fields : Array[String] = []
  let empty = @mooncsv.StringRecord::of(no_fields)
  assert_true(empty.is_empty())
  assert_eq(empty.length(), 0)
  assert_eq(empty.line(), 1)
  let named = @mooncsv.StringRecord::of(["k", "v"][:], line=3)
  assert_eq(named.get(0), Some("k"))
  assert_eq(named.get(1), Some("v"))
  assert_true(named.get(2) is None)
  assert_eq(named.get_by_name(headers=named, "v"), Some("v"))
  assert_eq(named.get_by_name(headers=named, "missing"), None)
}

///|
test "SourceReader over one-byte chunks without a header" {
  let source = @slice.BytesSource::of(b"1,2\n3,4")
  let reader = @mooncsv.SourceReader::from_source(
    source,
    dialect={ ..@mooncsv.Dialect::csv(), has_header: false, },
    chunk_size=1,
  )
  assert_true(reader.headers() is None)
  let first = reader.next_record().unwrap()
  assert_eq(first.fields(), ["1", "2"][:])
  assert_eq(first.line(), 1)
  let second = reader.next_record().unwrap()
  assert_eq(second.fields(), ["3", "4"][:])
  assert_eq(second.line(), 2)
  assert_true(reader.next_record() is None)

  let empty = @slice.BytesSource::of(b""[:])
  let empty_reader = @mooncsv.SourceReader::from_source(empty)
  assert_true(empty_reader.headers() is None)
  assert_true(empty_reader.next_record() is None)

  try {
    let _ = @mooncsv.SourceReader::from_source(source, chunk_size=0)
    fail("expected InvalidDialect for chunk_size 0")
  } catch {
    @mooncsv.InvalidDialect(_) => ()
    err => fail("unexpected error: \{err}")
  }
}

///|
test "ragged rows are refused unless flexible_arity is set" {
  try {
    let _ = @mooncsv.parse_string("a,b\n1,2,3\n")
    fail("expected ArityMismatch")
  } catch {
    @mooncsv.ArityMismatch(line=2, expected=2, got=3) => ()
    err => fail("unexpected error: \{err}")
  }
  let (header, rows) = @mooncsv.parse_string("a,b\n1\n2,3,4\n", dialect={
    ..@mooncsv.Dialect::csv(),
    flexible_arity: true,
  })
  assert_eq(header.unwrap().fields(), ["a", "b"][:])
  assert_eq(rows.length(), 2)
  assert_eq(rows[0].fields(), ["1"][:])
  assert_eq(rows[1].fields(), ["2", "3", "4"][:])
}

///|
test "quoted line breaks advance the line number of the next record" {
  let text = "a,b\n\"one\ntwo\",x\nlast,y\n"
  let (_, rows) = @mooncsv.parse_string(text)
  assert_eq(rows.length(), 2)
  assert_eq(rows[0].fields(), ["one\ntwo", "x"][:])
  assert_eq(rows[0].line(), 2)
  assert_eq(rows[1].line(), 4)
}

///|
test "error positions name the line and column or field" {
  try {
    let _ = @mooncsv.parse_string("a\n\"abc")
    fail("expected UnterminatedQuote")
  } catch {
    @mooncsv.UnterminatedQuote(line=2, col=5) => ()
    err => fail("unexpected error: \{err}")
  }
  try {
    let _ = @mooncsv.parse_string("a,b\n1,2\"x\n")
    fail("expected BareQuote")
  } catch {
    @mooncsv.BareQuote(line=2, col=4) => ()
    err => fail("unexpected error: \{err}")
  }
}

///|
test "Writer::to_string rejects invalid UTF-8 bytes" {
  let writer = @mooncsv.Writer::new()
  writer.write_bytes_fields([b"\xff"[:]])
  try {
    let _ = writer.to_string()
    fail("expected InvalidUtf8")
  } catch {
    @mooncsv.InvalidUtf8(line=0, field=0) => ()
    err => fail("unexpected error: \{err}")
  }
}
