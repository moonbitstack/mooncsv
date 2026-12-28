// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Packed binary CSV record storing all fields in one contiguous `Bytes` buffer.
///
/// Field `i` occupies slice `[prev_end, ends[i])` without allocating separate `Bytes` per cell.
#derive(Eq, Debug)
struct ByteRecord {
  payload : Bytes
  ends : Array[Int32]
  line_no : Int32
}

///|
pub impl Show for ByteRecord with fn output(self, logger) {
  logger.write_string(
    "ByteRecord(line=\{self.line_no}, fields=\{self.ends.length()})",
  )
}

///|
/// Construct an empty `ByteRecord`.
pub fn ByteRecord::empty(line~ : Int32 = 1) -> ByteRecord {
  { payload: b"", ends: [], line_no: line, }
}

///|
/// Pack an array of byte views into a contiguous `ByteRecord`.
pub fn ByteRecord::from_fields(
  fields : ArrayView[BytesView],
  line~ : Int32 = 1,
) -> ByteRecord {
  let mut total = 0
  for f in fields {
    total = total + f.length()
  }
  let buf = Buffer(capacity=total)
  let ends : Array[Int32] = []
  let mut acc = 0
  for f in fields {
    buf.write_bytesview(f)
    acc = acc + f.length()
    ends.push(acc)
  }
  { payload: buf.to_bytes(), ends, line_no: line, }
}

///|
/// Number of fields in the record.
pub fn ByteRecord::length(self : ByteRecord) -> Int32 {
  self.ends.length()
}

///|
/// Whether the record contains zero fields.
pub fn ByteRecord::is_empty(self : ByteRecord) -> Bool {
  self.ends.length() == 0
}

///|
/// 1-based starting line number of this record in the input stream.
pub fn ByteRecord::line(self : ByteRecord) -> Int32 {
  self.line_no
}

///|
/// Return a zero-copy view of field `index`, or `None` if out of range.
pub fn ByteRecord::get(self : ByteRecord, index : Int32) -> BytesView? {
  if index < 0 || index >= self.ends.length() {
    return None
  }
  let start = if index == 0 { 0 } else { self.ends[index - 1] }
  let end = self.ends[index]
  Some(self.payload[start:end])
}

///|
/// Return a zero-copy view of field `index`, aborting if out of range.
#alias("_[_]")
pub fn ByteRecord::at(self : ByteRecord, index : Int32) -> BytesView {
  match self.get(index) {
    Some(v) => v
    None => abort("ByteRecord index out of bounds: \{index}")
  }
}

///|
/// Iterate over all fields as zero-copy `BytesView` slices.
pub fn ByteRecord::iter(self : ByteRecord) -> Iter[BytesView] {
  let mut idx = 0
  let n = self.ends.length()
  Iter(fn() {
    if idx >= n {
      None
    } else {
      let start = if idx == 0 { 0 } else { self.ends[idx - 1] }
      let end = self.ends[idx]
      idx = idx + 1
      Some(self.payload[start:end])
    }
  })
}

///|
/// Materialize each field as an owned `Bytes`.
pub fn ByteRecord::to_array(self : ByteRecord) -> Array[Bytes] {
  let out : Array[Bytes] = []
  for i in 0..<self.ends.length() {
    let start = if i == 0 { 0 } else { self.ends[i - 1] }
    let end = self.ends[i]
    out.push(self.payload[start:end].to_owned())
  }
  out
}

///|
/// Decode every field as strict UTF-8 into a `StringRecord`.
pub fn ByteRecord::to_string_record(
  self : ByteRecord,
) -> StringRecord raise Refused {
  let cols : Array[String] = []
  for i in 0..<self.ends.length() {
    let start = if i == 0 { 0 } else { self.ends[i - 1] }
    let end = self.ends[i]
    let txt = @utf8.decode(self.payload[start:end]) catch {
      _ => raise InvalidUtf8(line=self.line_no, field=i)
    }
    cols.push(txt)
  }
  { cols, line_no: self.line_no, }
}

///|
/// Validated UTF-8 CSV record.
#derive(Eq, Debug)
struct StringRecord {
  cols : Array[String]
  line_no : Int32
}

///|
pub impl Show for StringRecord with fn output(self, logger) {
  logger.write_string(
    "StringRecord(line=\{self.line_no}, cols=\{self.cols.length()})",
  )
}

///|
/// Construct a `StringRecord` from string slices.
pub fn StringRecord::of(
  fields : ArrayView[String],
  line~ : Int32 = 1,
) -> StringRecord {
  { cols: fields.to_owned(), line_no: line, }
}

///|
/// Number of columns in the record.
pub fn StringRecord::length(self : StringRecord) -> Int32 {
  self.cols.length()
}

///|
/// Whether the record contains zero columns.
pub fn StringRecord::is_empty(self : StringRecord) -> Bool {
  self.cols.length() == 0
}

///|
/// 1-based starting line number of this record.
pub fn StringRecord::line(self : StringRecord) -> Int32 {
  self.line_no
}

///|
/// Field string at `index`, or `None` if out of range.
pub fn StringRecord::get(self : StringRecord, index : Int32) -> String? {
  if index < 0 || index >= self.cols.length() {
    None
  } else {
    Some(self.cols[index])
  }
}

///|
/// Field string at `index`, aborting if out of range.
#alias("_[_]")
pub fn StringRecord::at(self : StringRecord, index : Int32) -> String {
  match self.get(index) {
    Some(v) => v
    None => abort("StringRecord index out of bounds: \{index}")
  }
}

///|
/// Iterate over all decoded column strings.
pub fn StringRecord::iter(self : StringRecord) -> Iter[String] {
  self.cols.iter()
}

///|
/// Look up a field in `self` matching column `name` in `headers`.
pub fn StringRecord::get_by_name(
  self : StringRecord,
  headers~ : StringRecord,
  name : StringView,
) -> String? {
  let target = name.to_owned()
  for i, h in headers.cols {
    if h == target {
      return self.get(i)
    }
  }
  None
}

///|
/// Immutable slice over all decoded column strings.
pub fn StringRecord::fields(self : StringRecord) -> ArrayView[String] {
  self.cols[:]
}
