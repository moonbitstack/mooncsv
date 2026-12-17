<h1 align="center"><img src="docs/assets/logo.svg" alt="mooncsv mark" width="72" height="72"><br>mooncsv</h1>

<p align="center"><b>Streaming RFC 4180 CSV and TSV codec with zero-copy row views and real-time memory guards for MoonBit.</b></p>

<p align="center">
  <a href="https://moonbitstack.github.io/mooncsv/"><b>Home</b></a> ·
  <a href="https://moonbitstack.github.io/mooncsv/guide.html"><b>Guide</b></a> ·
  <a href="https://moonbitstack.github.io/mooncsv/api.html"><b>API</b></a> ·
  <a href="https://mooncakes.io/docs/moonbitstack/mooncsv"><b>Mooncakes</b></a> ·
  <a href="https://moonbitstack.github.io/mooncsv/playground.html"><b>Playground</b></a>
</p>

<p align="center"><sub>continuous form · RFC 4180 · CSV / TSV / custom delimiters · wasm · wasm-gc · js · native</sub></p>

---

```moonbit
let wire = "name,born\nAda,1815\n\"Hopper, Grace\",1906\n"
let (header, rows) = @mooncsv.parse_string(wire)
let h = header.unwrap()
assert_eq(rows[1].get_by_name(headers=h, "name"), Some("Hopper, Grace"))
assert_eq(rows[1].line(), 3)
```

`mooncsv` is the pure wire-format codec: it reads and writes delimited text and
knows nothing about frames, queries or storage. A record is one packed `Bytes`
buffer whose fields are `BytesView` slices; limits are enforced byte by byte
before buffering; the push parser survives any chunk split, from one byte up.

## Install

```bash
moon add moonbitstack/mooncsv
```

## Read a record

`parse_string` returns the header (when `has_header` is true, the default) and
the data records. `parse_bytes` stops before UTF-8 validation and returns
`ByteRecord` values whose `get(i)` hands back a zero-copy `BytesView`.

```moonbit
let (_, raw_rows) = @mooncsv.parse_bytes(b"id,note\r\n7,\"a,b\"\r\n"[:])
let row = raw_rows[0]
assert_eq(row.line(), 2)
assert_eq(row.get(1).unwrap().length(), 3)
assert_eq(row.to_string_record().get(1), Some("a,b"))
```

## Stream a chunk at a time

`StreamReader::push` carries quote, escape, comment and CRLF state across
calls, and `finish()` flushes a last record with no trailing newline.

```moonbit
let chunked = @mooncsv.StreamReader::new(dialect={
  ..@mooncsv.Dialect::csv(),
  has_header: false,
})
let source = b"id,note\n7,\"a,b\"\n"
let seen : Array[@mooncsv.ByteRecord] = []
for i in 0..<source.length() {
  for rec in chunked.push(source[i:i + 1]) {
    seen.push(rec)
  }
}
assert_eq(seen.length(), 2)
assert_eq(seen[1].get(1).unwrap().length(), 3)
```

`max_field_bytes`, `max_record_bytes` and `max_fields` are checked inside
`push` before each incoming byte is buffered. Crossing a ceiling raises
`Exceeded(kind~, limit~, got~)` immediately, without waiting for a delimiter or
a newline.

## Pull from a byte source

`SourceReader` pulls fixed blocks from any `@slice.ByteSource` (`BytesSource`,
`SegmentedSource`, a file, …) with constant buffer memory.

```moonbit
let src = @slice.BytesSource::of(b"k,v\nalpha,10\n")
let pull = @mooncsv.SourceReader::from_source(src, chunk_size=3)
assert_eq(pull.headers().unwrap().fields(), ["k", "v"][:])
assert_eq(pull.next_record().unwrap().fields(), ["alpha", "10"][:])
```

## Dialects and writing

Presets are `Dialect::csv()`, `tsv()`, `excel()` and `unix()`. Overlay any
field with a `DialectPatch` through `Dialect::merge`; the settled dialect is
validated. `Writer` emits fields under `QuoteStyle::Necessary`, `Always`,
`NonNumeric` or `Never`, with LF or CRLF record endings.

```moonbit
let dialect = @mooncsv.Dialect::csv().merge({
  ..@mooncsv.DialectPatch::empty(),
  delimiter: Some(b';'),
  quote_style: Some(@mooncsv.Always),
})
let writer = @mooncsv.Writer::new(dialect~)
writer.write_fields(["a;b", "1"][:])
assert_eq(writer.to_string(), "\"a;b\";\"1\"\n")
```

## Refusals

One `Refused` error type names the position: `UnterminatedQuote` and
`BareQuote` carry `line~` and `col~`; `ArityMismatch` carries `line~`,
`expected~` and `got~`; `InvalidUtf8` carries `line~` and `field~`;
`Exceeded` carries `kind~`, `limit~` and `got~`; `InvalidDialect` carries a
message about conflicting bytes or impossible ceilings.

## Conformance

- RFC 4180 dialect parsing, streaming `ByteRecord` / `StringRecord`
  equivalence, and bounded-memory truncation verified against four targets
  (`wasm`, `wasm-gc`, `js`, `native`).
- Chunk-split invariance and pre-buffer bounds also checked with Z3 via
  `scripts/verify_formal.py`.
- The site's live printer and every documentation snippet are compiled from
  this repository in CI.

## Develop

```bash
moon test --target all
moon run src/examples/01-csv-tour
moon run src/examples/02-guide
python3 scripts/gen_api.py
python3 scripts/check_snippets.py
python3 scripts/check_site.py
```

## Licence

Apache-2.0. See [LICENSE](LICENSE).
