<h1 align="center">mooncsv</h1>

<p align="center"><b>Streaming RFC 4180 CSV and TSV codec with real-time bounded memory limits for MoonBit.</b></p>

---

```moonbit
// Format and parse RFC 4180 CSV with UTF-8 decoding and header lookup.
let wire = @mooncsv.dumps(
  [["ada", "1815"], ["grace, hopper", "1906"]],
  headers=["name", "born"][:],
)
let (headers, rows) = @mooncsv.parse_string(wire)
assert_eq(rows[1].get_by_name(headers=headers.unwrap(), "name"), Some("grace, hopper"))

// Pull streaming across arbitrary segmented @slice.ByteSource chunks.
let src = @slice.BytesSource::of(b"k,v\nx,1\ny,2\n"[:])
let reader = @mooncsv.SourceReader::from_source(src, chunk_size=4)
assert_eq(reader.next_record().unwrap().fields(), ["x", "1"][:])
```

## Features

- Chunk-safe push `StreamReader` (`1`-byte splits across escaped `""` quotes and `\r\n` match whole-buffer parsing)
- Real-time `max_field_bytes`, `max_record_bytes`, and `max_fields` caps enforced before buffering
- Pull `SourceReader` over `@moonvar/slice` `ByteSource` in $O(1)$ chunk memory
- Dialect presets (`csv`, `tsv`, `excel`, `unix`) composable via `@moonknob.Merge`

## Install

```bash
moon add moonbitstack/mooncsv
```

## Conformance

- RFC 4180 dialect parsing, streaming `ByteRecord`/`StringRecord` equivalence, and bounded-memory truncation verified with Z3 (`scripts/verify_formal.py`) and 4-target tests.

## Licence

Apache-2.0. See [LICENSE](LICENSE).
