// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Reusable flat record cursor backed by one contiguous byte array and compact
/// field end-offset array for zero per-row buffer reallocation across large scans.
struct FlatRecord {
  mut raw : FixedArray[Byte]
  mut len : Int32
  offsets : Array[Int32]
  mut line_no : Int32
  mut grow_count : Int32
}

///|
/// Allocate a reusable `FlatRecord` with pre-sized byte and field capacities.
pub fn FlatRecord::new(
  capacity~ : Int32 = 256,
  fields~ : Int32 = 16,
) -> FlatRecord {
  let cap = if capacity < 1 { 1 } else { capacity }
  let fcap = if fields < 1 { 1 } else { fields }
  {
    raw: FixedArray::make(cap, b'\x00'),
    len: 0,
    offsets: Array(capacity=fcap),
    line_no: 1,
    grow_count: 0,
  }
}

///|
/// Reset length and field offsets while keeping allocated backing storage intact.
pub fn FlatRecord::clear(self : FlatRecord) -> Unit {
  self.len = 0
  self.offsets.clear()
  self.line_no = 1
}

///|
/// Number of fields currently stored in this cursor.
pub fn FlatRecord::length(self : FlatRecord) -> Int32 {
  self.offsets.length()
}

///|
/// Whether the cursor currently holds zero fields.
pub fn FlatRecord::is_empty(self : FlatRecord) -> Bool {
  self.offsets.length() == 0
}

///|
/// 1-based starting line number of the current record.
pub fn FlatRecord::line(self : FlatRecord) -> Int32 {
  self.line_no
}

///|
/// Total payload bytes currently stored across all fields.
pub fn FlatRecord::byte_length(self : FlatRecord) -> Int32 {
  self.len
}

///|
/// Current backing byte buffer capacity.
pub fn FlatRecord::capacity(self : FlatRecord) -> Int32 {
  self.raw.length()
}

///|
/// Number of times the backing byte buffer had to grow since construction.
pub fn FlatRecord::grow_count(self : FlatRecord) -> Int32 {
  self.grow_count
}

///|
/// View of the monotonically non-decreasing field end offsets.
pub fn FlatRecord::offsets_view(self : FlatRecord) -> ArrayView[Int32] {
  self.offsets[:]
}

///|
fn FlatRecord::ensure_capacity(self : FlatRecord, extra : Int32) -> Unit {
  let needed = self.len + extra
  let cur = self.raw.length()
  if needed <= cur {
    return
  }
  let mut next = cur
  while next < needed {
    next = next * 2
  }
  let grown = FixedArray::make(next, b'\x00')
  for i in 0..<self.len {
    grown[i] = self.raw[i]
  }
  self.raw = grown
  self.grow_count = self.grow_count + 1
}

///|
/// Append a single byte into the current field without reallocating when capacity suffices.
pub fn FlatRecord::push_byte(self : FlatRecord, b : Byte) -> Unit {
  self.ensure_capacity(1)
  self.raw[self.len] = b
  self.len = self.len + 1
}

///|
/// Append a byte slice into the current field.
pub fn FlatRecord::push_bytes(self : FlatRecord, data : BytesView) -> Unit {
  let n = data.length()
  if n == 0 {
    return
  }
  self.ensure_capacity(n)
  for i in 0..<n {
    self.raw[self.len + i] = data[i]
  }
  self.len = self.len + n
}

///|
/// Seal the current field by recording the current byte write cursor as its end offset.
pub fn FlatRecord::finish_field(self : FlatRecord) -> Unit {
  self.offsets.push(self.len)
}

///|
/// Set the 1-based starting line number for the current record.
pub fn FlatRecord::set_line(self : FlatRecord, line : Int32) -> Unit {
  self.line_no = line
}

///|
/// Return the `(start, end)` byte range of field `index`, or `None` if out of range.
pub fn FlatRecord::field_range(
  self : FlatRecord,
  index : Int32,
) -> (Int32, Int32)? {
  if index < 0 || index >= self.offsets.length() {
    return None
  }
  let start = if index == 0 { 0 } else { self.offsets[index - 1] }
  let end = self.offsets[index]
  Some((start, end))
}

///|
/// Compare field `index` directly against `target` bytes with zero heap allocation.
pub fn FlatRecord::field_eq(
  self : FlatRecord,
  index : Int32,
  target : BytesView,
) -> Bool {
  match self.field_range(index) {
    None => false
    Some((start, end)) => {
      let flen = end - start
      if flen != target.length() {
        return false
      }
      for i in 0..<flen {
        if self.raw[start + i] != target[i] {
          return false
        }
      }
      true
    }
  }
}

///|
/// Copy field `index` into an owned `Bytes`, or `None` if out of range.
pub fn FlatRecord::get_bytes(self : FlatRecord, index : Int32) -> Bytes? {
  match self.field_range(index) {
    None => None
    Some((start, end)) => {
      let n = end - start
      Some(Bytes::makei(n, fn(i) { self.raw[start + i] }))
    }
  }
}

///|
/// Return a `BytesView` of field `index`, or `None` if out of range.
pub fn FlatRecord::get(self : FlatRecord, index : Int32) -> BytesView? {
  match self.get_bytes(index) {
    Some(b) => Some(b[:])
    None => None
  }
}

///|
/// Return field `index` as a `BytesView`, aborting if out of range.
#alias("_[_]")
pub fn FlatRecord::at(self : FlatRecord, index : Int32) -> BytesView {
  match self.get(index) {
    Some(v) => v
    None => abort("FlatRecord index out of bounds: \{index}")
  }
}

///|
/// Decode field `index` as strict UTF-8, or `None` if out of range.
pub fn FlatRecord::get_string(
  self : FlatRecord,
  index : Int32,
) -> String? raise Refused {
  match self.get_bytes(index) {
    None => None
    Some(b) => {
      let s = @utf8.decode(b[:]) catch {
        _ => raise InvalidUtf8(line=self.line_no, field=index)
      }
      Some(s)
    }
  }
}

///|
/// Iterate over all fields in this cursor.
pub fn FlatRecord::iter(self : FlatRecord) -> Iter[BytesView] {
  let mut idx = 0
  let n = self.offsets.length()
  Iter(fn() {
    if idx >= n {
      None
    } else {
      let view = self.get(idx)
      idx = idx + 1
      view
    }
  })
}

///|
/// Populate `self` in place from a `ByteRecord` while reusing backing capacity.
pub fn FlatRecord::load_byte_record(
  self : FlatRecord,
  rec : ByteRecord,
) -> Unit {
  self.clear()
  self.line_no = rec.line_no
  let total = rec.payload.length()
  if total > 0 {
    self.ensure_capacity(total)
    for i in 0..<total {
      self.raw[i] = rec.payload[i]
    }
    self.len = total
  }
  for end in rec.ends {
    self.offsets.push(end)
  }
}

///|
/// Materialize the current contents into an immutable `ByteRecord`.
pub fn FlatRecord::to_byte_record(self : FlatRecord) -> ByteRecord {
  let payload = Bytes::makei(self.len, fn(i) { self.raw[i] })
  { payload, ends: self.offsets.copy(), line_no: self.line_no, }
}

///|
/// Decode all fields of the current record as strict UTF-8 into a `StringRecord`.
pub fn FlatRecord::to_string_record(
  self : FlatRecord,
) -> StringRecord raise Refused {
  self.to_byte_record().to_string_record()
}

///|
pub impl Show for FlatRecord with fn output(self, logger) {
  logger.write_string(
    "FlatRecord(line=\{self.line_no}, fields=\{self.offsets.length()}, bytes=\{self.len})",
  )
}
