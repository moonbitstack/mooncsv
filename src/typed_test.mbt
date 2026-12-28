// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
#derive(Eq, Debug)
priv struct Person {
  id : Int32
  name : String
  score : Double
  active : Bool
}

///|
impl @mooncsv.RowCodec for Person with fn decode_row(cursor) {
  {
    id: cursor.req_int("id"),
    name: cursor.req_str("name"),
    score: cursor.req_float("score"),
    active: cursor.req_bool("active"),
  }
}

///|
impl @mooncsv.RowCodec for Person with fn encode_row(self) {
  [
    self.id.to_string(),
    self.name,
    self.score.to_string(),
    self.active.to_string(),
  ]
}

///|
#derive(FromJson, ToJson)
priv struct Item {
  sku : String
  qty : Int32
  price : Double
}

///|
test "ScalarKind infers Int64, IsoDate, IsoTimestamp with null_values" {
  assert_eq(
    @mooncsv.infer_column(["10", "NA", "999999999999"][:]),
    @mooncsv.ScalarKind::Int64,
  )
  assert_eq(
    @mooncsv.infer_column(["2026-01-01", "N/A", "2026-12-31"][:]),
    @mooncsv.ScalarKind::IsoDate,
  )
  assert_eq(
    @mooncsv.infer_column(["2026-01-01", "2026-01-02T10:30:00Z", "null"][:]),
    @mooncsv.ScalarKind::IsoTimestamp,
  )
  assert_eq(
    @mooncsv.infer_column(
      ["1.5", "missing", "2.5"][:],
      null_values=["missing"][:],
    ),
    @mooncsv.ScalarKind::Float,
  )
}

///|
test "HeaderMap and Projection skip invalid UTF-8 in unselected columns" {
  let hdr = @mooncsv.StringRecord::of(["id", "raw", "name"][:])
  let hm = @mooncsv.HeaderMap::from_headers(hdr)
  assert_true(hm.contains("name"))
  assert_eq(hm.index_of("name"), Some(2))
  assert_eq(hm.length(), 3)

  let proj = @mooncsv.Projection::by_names(hm, ["id", "name"][:])
  assert_eq(proj.selected_count(), 2)
  let raw = b"id,raw,name\n1,\xff\xfe,Ada\n2,\x80\x81,Grace\n"
  let projected = @mooncsv.parse_projected_bytes(raw[:], proj)
  assert_eq(projected.length(), 2)
  assert_eq(projected[0].to_string_record().fields(), ["1", "Ada"][:])
  assert_eq(projected[1].to_string_record().fields(), ["2", "Grace"][:])
}

///|
test "RowCodec and FromJson/ToJson typed row round-trip" {
  let text = "id,name,score,active\n1,Ada,9.5,true\n2,Grace,10,false\n"
  let people : Array[Person] = @mooncsv.decode_rows_with(text)
  assert_eq(people.length(), 2)
  assert_eq(people[0].name, "Ada")
  assert_eq(people[1].active, false)
  let re_csv = @mooncsv.encode_rows_with(
    ["id", "name", "score", "active"][:],
    people[:],
  )
  let people2 : Array[Person] = @mooncsv.decode_rows_with(re_csv)
  assert_eq(people2, people)

  // Bad int reports exact line and column
  try {
    let _ : Array[Person] = @mooncsv.decode_rows_with(
      "id,name,score,active\nnot_a_num,Ada,9.5,true\n",
    )
    fail("expected InvalidDialect with line and column")
  } catch {
    @mooncsv.InvalidDialect(msg) => {
      assert_true(msg.contains("line 2"))
      assert_true(msg.contains("id"))
    }
    e => fail("unexpected error: \{e}")
  }

  let items_csv = "sku,qty,price\nA1,3,12.5\nB2,1,99\n"
  let items : Array[Item] = @mooncsv.decode_rows(items_csv)
  assert_eq(items.length(), 2)
  assert_eq(items[0].sku, "A1")
  assert_eq(items[0].qty, 3)
  let items_out = @mooncsv.encode_rows(["sku", "qty", "price"][:], items[:])
  assert_eq(items_out, "sku,qty,price\nA1,3,12.5\nB2,1,99\n")
}

///|
test "to_json_rows and from_json_rows typed round-trip" {
  let csv = "id,name,score,active,note\n1,Ada,9.5,true,hello\n2,Grace,NA,false,null\n"
  let jrows = @mooncsv.to_json_rows(csv)
  assert_eq(jrows.length(), 2)
  assert_true(jrows[0] is Object(_))
  let out = @mooncsv.from_json_rows(
    jrows[:],
    headers=["id", "name", "score", "active", "note"][:],
  )
  assert_eq(
    out, "id,name,score,active,note\n1,Ada,9.5,true,hello\n2,Grace,,false,\n",
  )
}
