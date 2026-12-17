// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn main {
  // 1. First row
  let wire = "name,born\nAda,1815\nGrace,1906\n"
  let (header, rows) = @mooncsv.parse_string(wire)
  let h = header.unwrap()
  println("header line \{h.line()}: \{h.length()} fields")
  for field in h.fields() {
    println("  column: \{field}")
  }
  println("row \{rows.length()} lines, Grace is on line \{rows[1].line()}")
  assert_eq(rows[1].get_by_name(headers=h, "name"), Some("Grace"))

  // 2. Dialects and patches
  let merged = @mooncsv.Dialect::csv().merge({
    ..@mooncsv.DialectPatch::empty(),
    delimiter: Some(b';'),
    terminator: Some(@mooncsv.CrLf),
  })
  let out = @mooncsv.dumps([["a;b", "c"], ["1", "2"]], dialect=merged)
  println(
    "merged delimiter=\{merged.delimiter == b';'} crlf=\{merged.terminator == @mooncsv.CrLf}",
  )
  println("output bytes: \{out.length()}")
  println(out)

  // 3. Byte records, zero copy
  let (_, raw_rows) = @mooncsv.parse_bytes(b"id,note\r\n7,\"a,b\"\r\n"[:])
  let row = raw_rows[0]
  let note = row.get(1).unwrap()
  let decoded = row.to_string_record()
  assert_eq(decoded.get(0), Some("7"))
  assert_eq(decoded.get(1), Some("a,b"))
  println(
    "line=\{row.line()} fields=\{row.length()} note bytes=\{note.length()}",
  )

  // 4. Writer quoting
  let w = @mooncsv.Writer::new(dialect={
    ..@mooncsv.Dialect::csv(),
    quote_style: @mooncsv.NonNumeric,
  })
  w.write_fields(["id", "42", "3.5", "hello"][:])
  println(w.to_string())

  // 5. Push streaming, one byte at a time
  let source = b"a,b\n1,x\n2,z"
  let reader = @mooncsv.StreamReader::new(dialect={
    ..@mooncsv.Dialect::csv(),
    has_header: false,
  })
  let records : Array[@mooncsv.ByteRecord] = []
  for i in 0..<source.length() {
    for rec in reader.push(source[i:i + 1]) {
      records.push(rec)
    }
  }
  match reader.finish() {
    Some(last) => records.push(last)
    None => ()
  }
  println("records: \{records.length()}")
  for rec in records {
    let fields = rec.to_string_record().fields()
    println("line \{rec.line()}: \{fields[0]} + \{fields[1]}")
  }

  // 6. Pull streaming from a byte source
  let src = @slice.BytesSource::of(b"k,v\nalpha,10\nbeta,20\n")
  let pull = @mooncsv.SourceReader::from_source(src, chunk_size=3)
  let pull_header = pull.headers().unwrap()
  let first = pull.next_record().unwrap()
  let second = pull.next_record().unwrap()
  println("header: \{pull_header.fields()[0]} / \{pull_header.fields()[1]}")
  println("first: \{first.get(0).unwrap()}")
  println("second: \{second.get(1).unwrap()}")
  assert_true(pull.next_record() is None)

  // 7. When it refuses
  try {
    let _ = @mooncsv.parse_string("a,b\n1,2\"x\n")
  } catch {
    @mooncsv.BareQuote(line~, col~) =>
      println("BareQuote at line \{line}, col \{col}")
    err => println(err)
  }
  try {
    let _ = @mooncsv.parse_string("a,b\n1\n")
  } catch {
    @mooncsv.ArityMismatch(line~, expected~, got~) =>
      println("ArityMismatch line \{line}: want \{expected}, got \{got}")
    err => println(err)
  }
  let tiny = {
    ..@mooncsv.Dialect::csv(),
    has_header: false,
    max_field_bytes: 4,
  }
  try {
    let _ = @mooncsv.StreamReader::new(dialect=tiny).push(b"abcde"[:])
  } catch {
    @mooncsv.Exceeded(kind~, limit~, got~) =>
      println("Exceeded \{kind}: limit \{limit}, got \{got}")
    err => println(err)
  }
}
