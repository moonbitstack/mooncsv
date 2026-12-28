// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct CollectSink {
  chunks : Array[Bytes]
}

///|
impl @mooncsv.ByteSink for CollectSink with fn write_chunk(self, chunk) {
  self.chunks.push(chunk.to_owned())
}

///|
test "Dialect::resolve three-layer merge, BOM stripping, and skip_blank_lines" {
  let cfg : @mooncsv.DialectPatch = {
    ..@mooncsv.DialectPatch::empty(),
    delimiter: Some(b';'),
    terminator: Some(@mooncsv.CrLf),
  }
  let resolved = @mooncsv.Dialect::csv().resolve(
    config=cfg,
    has_header=false,
    bom=true,
  )
  assert_eq(resolved.delimiter, b';')
  assert_eq(resolved.terminator, @mooncsv.CrLf)
  assert_eq(resolved.has_header, false)
  assert_eq(resolved.bom, true)

  // UTF-8 BOM stripped across 1-byte chunks
  let bom_data = b"\xef\xbb\xbfa;b\r\n1;2\r\n"
  let sr = @mooncsv.StreamReader::new(dialect=resolved)
  let rows : Array[@mooncsv.ByteRecord] = []
  for i in 0..<bom_data.length() {
    for r in sr.push(bom_data[i:i + 1]) {
      rows.push(r)
    }
  }
  match sr.finish() {
    Some(last) => rows.push(last)
    None => ()
  }
  assert_eq(rows.length(), 2)
  assert_eq(rows[0].to_string_record().fields(), ["a", "b"][:])
  assert_eq(rows[1].to_string_record().fields(), ["1", "2"][:])

  // False-positive partial BOM prefix is replayed faithfully
  let not_bom = b"\xefx;y\n"
  let (_, nb_rows) = @mooncsv.parse_bytes(not_bom[:], dialect=resolved)
  assert_eq(nb_rows.length(), 1)
  assert_eq(nb_rows[0].get(0), Some(b"\xefx"[:]))

  // Writer emits UTF-8 BOM when bom=true
  let out = @mooncsv.dumps([["1", "2"]], dialect=resolved)
  assert_true(out.has_prefix("\u{feff}"))
  assert_eq(out, "\u{feff}1;2\r\n")

  // skip_blank_lines=false retains blank records
  let keep_blanks = @mooncsv.Dialect::csv().resolve(
    has_header=false,
    flexible_arity=true,
    skip_blank_lines=false,
  )
  let (_, b_rows) = @mooncsv.parse_string("a\n\nb\n", dialect=keep_blanks)
  assert_eq(b_rows.length(), 3)
  assert_eq(b_rows[1].fields(), [""][:])
}

///|
test "ByteRecord and StringRecord indexing alias and Iter" {
  let br = @mooncsv.ByteRecord::from_fields([b"alpha"[:], b"beta"[:]], line=2)
  assert_eq(br[0], b"alpha"[:])
  assert_eq(br[1], b"beta"[:])
  let collected_b : Array[BytesView] = []
  for f in br.iter() {
    collected_b.push(f)
  }
  assert_eq(collected_b, [b"alpha"[:], b"beta"[:]])

  let sr = br.to_string_record()
  assert_eq(sr[0], "alpha")
  assert_eq(sr[1], "beta")
  let collected_s : Array[String] = []
  for f in sr.iter() {
    collected_s.push(f)
  }
  assert_eq(collected_s, ["alpha", "beta"])
}

///|
test "FlatRecord reuses backing buffer with zero reallocations across rows" {
  let buf = Buffer(capacity=4096)
  buf.write_bytesview(b"id,name,val\n"[:])
  for i in 0..<200 {
    let row = "\{i},item\{i},\{i * 3}\n"
    buf.write_bytesview(@utf8.encode(row)[:])
  }
  let src = @slice.BytesSource::of(buf.to_bytes()[:])
  let reader = @mooncsv.SourceReader::from_source(src, chunk_size=64)
  let hdr = reader.headers().unwrap()
  assert_eq(hdr[0], "id")
  let flat = @mooncsv.FlatRecord::new(capacity=128, fields=8)
  let initial_cap = flat.capacity()
  let mut count = 0
  let mut found_42 = false
  while reader.read_flat(flat) {
    if flat.field_eq(0, b"42"[:]) {
      found_42 = true
      assert_eq(flat.get_string(1), Some("item42"))
      assert_eq(flat.get_string(2), Some("126"))
    }
    count = count + 1
  }
  assert_eq(count, 200)
  assert_true(found_42)
  assert_eq(flat.capacity(), initial_cap)
  assert_eq(flat.grow_count(), 0)
}

///|
test "SourceReader::iter and find_record_boundary resynchronization" {
  let text = "a,b\n1,\"hello\nworld\"\n2,ok\n3,done\n"
  let raw = @utf8.encode(text)
  let src = @slice.BytesSource::of(raw[:])
  let reader = @mooncsv.SourceReader::from_source(src, chunk_size=5)
  let seen : Array[String] = []
  for item in reader.iter() {
    match item {
      Ok(r) => seen.push(r[0])
      Err(e) => fail("unexpected error: \{e}")
    }
  }
  assert_eq(seen, ["1", "2", "3"])

  let b0 = @mooncsv.find_record_boundary(src, 0L)
  assert_eq(b0, 0L)
  let b1 = @mooncsv.find_record_boundary(src, 1L)
  assert_eq(b1, 4L)
  let b_end = @mooncsv.find_record_boundary(src, raw.length().to_int64())
  assert_eq(b_end, raw.length().to_int64())
}

///|
test "ByteSink streaming flush and OWASP formula injection sanitization" {
  let sink : CollectSink = { chunks: [], }
  let w = @mooncsv.Writer::new(sanitize_formulas=true)
  w.write_fields(
    ["=CMD|' /C calc'!A0", "+1+1", "-2+3", "@SUM(A1)", "-3.5", "42"][:],
  )
  w.flush_to(sink)
  w.write_fields(["ok", "safe"][:])
  w.flush_to(sink)
  assert_eq(sink.chunks.length(), 2)
  assert_eq(
    @utf8.decode(sink.chunks[0][:]),
    "'=CMD|' /C calc'!A0,'+1+1,'-2+3,'@SUM(A1),-3.5,42\n",
  )
  assert_eq(@utf8.decode(sink.chunks[1][:]), "ok,safe\n")
}

///|
test "sniff detects delimiter, preamble skip_rows, header, and BOM" {
  let tsv = "\u{feff}id\tname\tscore\n1\tAda\t9.5\n2\tGrace\t10.0\n"
  let r1 = @mooncsv.sniff(@utf8.encode(tsv)[:])
  assert_eq(r1.dialect.delimiter, b'\t')
  assert_eq(r1.dialect.bom, true)
  assert_eq(r1.dialect.has_header, true)
  assert_eq(r1.skip_rows, 0)
  assert_true(r1.confidence > 0.7)

  let semi_banner = "Exported by tool\nCopyright 2026\n# Meta\nid;price;active\n1;12.5;true\n2;24.0;false\n3;9.9;true\n"
  let r2 = @mooncsv.sniff(@utf8.encode(semi_banner)[:])
  assert_eq(r2.dialect.delimiter, b';')
  assert_eq(r2.skip_rows, 3)
  assert_eq(r2.dialect.has_header, true)
  assert_true(r2.confidence > 0.7)

  let pipe_no_hdr = "1|10.5|true\n2|20.0|false\n3|30.5|true\n"
  let r3 = @mooncsv.sniff(@utf8.encode(pipe_no_hdr)[:])
  assert_eq(r3.dialect.delimiter, b'|')
  assert_eq(r3.dialect.has_header, false)
}

///|
test "ParsePolicy handles skip_rows, ragged normalization, and Quarantine" {
  let dirty = "Report Title\nGenerated Today\nid,name,note\n1,Ada,ok\n2,bad\"quote,oops\n3,Grace\n4,Linus,a,b,c\n"
  let bad : Array[@mooncsv.BadRow] = []
  let policy = @mooncsv.ParsePolicy::permissive(
    skip_rows=2,
    ragged=PadEmpty,
    on_bad_row=Quarantine(bad),
  )
  let (hdr, rows) = @mooncsv.parse_policy(dirty, policy~)
  assert_eq(hdr.unwrap().fields(), ["id", "name", "note"][:])
  assert_eq(bad.length(), 1)
  assert_eq(bad[0].line, 5)
  assert_eq(rows.length(), 3)
  assert_eq(rows[0].fields(), ["1", "Ada", "ok"][:])
  assert_eq(rows[1].fields(), ["3", "Grace", ""][:])

  let (_, trunc_rows) = @mooncsv.parse_policy(
    "a,b\n1,2,3,4\n",
    policy=@mooncsv.ParsePolicy::permissive(ragged=Truncate),
  )
  assert_eq(trunc_rows[0].fields(), ["1", "2"][:])

  let (_, collect_rows) = @mooncsv.parse_policy(
    "a,b\n1,2,3,4\n",
    policy=@mooncsv.ParsePolicy::permissive(ragged=CollectRest),
  )
  assert_eq(collect_rows[0].fields(), ["1", "2,3,4"][:])
}
