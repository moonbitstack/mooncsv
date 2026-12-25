// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "infer_column, infer_schema, StringRecord::to_map, and loads_maps" {
  let csv =
    #|id,score,active,note
    #|1,9.5,true,hello
    #|2,10,FALSE,
    #|3,-4.25,True,world
  let (hdr_opt, rows) = @mooncsv.parse_string(csv[:])
  let hdr = hdr_opt.unwrap()
  let schema = @mooncsv.infer_schema(hdr, rows[:])
  assert_eq(schema, [
    ("id", @mooncsv.ScalarKind::Int),
    ("score", @mooncsv.ScalarKind::Float),
    ("active", @mooncsv.ScalarKind::Bool),
    ("note", @mooncsv.ScalarKind::Str),
  ])
  assert_eq(@mooncsv.infer_column(["", "  "][:]), @mooncsv.ScalarKind::Empty)
  assert_eq(
    @mooncsv.infer_column(["1e5", "2.5"][:]),
    @mooncsv.ScalarKind::Float,
  )
  assert_eq(@mooncsv.infer_column(["1", "true"][:]), @mooncsv.ScalarKind::Str)

  let maps = @mooncsv.loads_maps(csv[:])
  assert_eq(maps.length(), 3)
  assert_eq(maps[0].get("id"), Some("1"))
  assert_eq(maps[0].get("score"), Some("9.5"))
  assert_eq(maps[1].get("note"), Some(""))
  assert_eq(maps[2].get("active"), Some("True"))
}
