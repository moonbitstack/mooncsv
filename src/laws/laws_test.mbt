///|
test "mooncsv formal laws" {
  assert_eq(@laws.clamp_field_limit(0), 1)
  assert_eq(@laws.clamp_field_limit(2000000), 1048576)
  assert_eq(@laws.clamp_field_limit(4096), 4096)
  assert_eq(@laws.remaining_row_budget(10, 100), 90)
  assert_true(@laws.valid_col_index(2, 5))
}
