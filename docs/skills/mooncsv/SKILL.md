---
name: mooncsv
description: "Stream, parse, validate, and serialize RFC 4180 CSV and TSV tables in MoonBit with moonbitstack/mooncsv, including real-time field/record memory caps, ByteSource pull reading, and moonknob dialect overlays."
---

# mooncsv

```bash
moon add moonbitstack/mooncsv
```

Streaming RFC 4180 CSV and TSV codec built over `moonvar/slice` and `moonknob`.

## Streaming and headers

```moonbit
test "csv roundtrip" {
  let out = @mooncsv.dumps([["1", "hello, world"]], headers=["id", "msg"][:])
  let (hdr, rows) = @mooncsv.parse_string(out)
  assert_eq(rows[0].get_by_name(headers=hdr.unwrap(), "msg"), Some("hello, world"))
}
```

## Real-time bounds

```moonbit
test "bounded reader" {
  let r = @mooncsv.StreamReader::new(dialect={ ..@mooncsv.Dialect::csv(), has_header: false, max_field_bytes: 4 })
  let mut cut = false
  try {
    let _ = r.push(b"abcde"[:])
  } catch {
    @mooncsv.Exceeded(_) => cut = true
    _ => ()
  }
  assert_true(cut)
}
```
