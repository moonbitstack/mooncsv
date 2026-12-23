///|
/// Clamp a CSV field byte limit to `[1, 1048576]`.
pub fn clamp_field_limit(
  n : Int32,
) -> Int32 where {
  proof_ensure: r => valid_field_limit(r),
} {
  if n < 1 {
    1
  } else if n > 1048576 {
    1048576
  } else {
    n
  }
}

///|
/// Compute the remaining CSV row budget without underflowing zero.
pub fn remaining_row_budget(
  used : Int32,
  limit : Int32,
) -> Int32 where {
  proof_require: used >= 0 && limit >= 0 && used <= limit,
  proof_ensure: r => r >= 0 && used + r == limit,
} {
  limit - used
}

///|
/// Verify that a CSV column index lies within `[0, cols)`.
pub fn valid_col_index(
  col : Int32,
  cols : Int32,
) -> Bool where {
  proof_require: cols >= 1 && col >= 0 && col < cols,
  proof_ensure: r => r,
} {
  cols >= 1 && col >= 0 && col < cols
}
