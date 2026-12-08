// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn main {
  try {
    let csv = @mooncsv.dumps(
      [["ada", "1815"], ["grace", "1906"]],
      headers=["name", "born"][:],
    )
    println(csv)
    let src = @slice.SegmentedSource::of([b"name,born\n"[:], b"alan,1912\n"[:]])
    let r = @mooncsv.SourceReader::from_source(src, chunk_size=4)
    let h = r.headers().unwrap()
    let row = r.next_record().unwrap()
    println("first=\{row.get_by_name(headers=h, "name").unwrap()}")
  } catch {
    err => println("error: \{err}")
  }
}
