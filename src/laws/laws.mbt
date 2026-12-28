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

///|
/// Verify `FlatRecord` field offset monotonicity and buffer capacity safety.
pub fn flat_offset_monotonic(
  prev : Int32,
  cur : Int32,
  cap : Int32,
) -> Bool where {
  proof_require: prev >= 0 && cur >= prev && cur <= cap,
  proof_ensure: r => r && valid_flat_offset(prev, cur, cap),
} {
  prev >= 0 && cur >= prev && cur <= cap
}

///|
/// Verify that a column projection selects no more columns than the source table width.
pub fn projection_card_bound(
  selected : Int32,
  total : Int32,
) -> Bool where {
  proof_require: selected >= 0 && total >= 0 && selected <= total,
  proof_ensure: r => r && valid_proj_card(selected, total),
} {
  selected >= 0 && total >= 0 && selected <= total
}

///|
/// Verify that parallel split cut-points partition `[start, stop)` without overlap or gap.
pub fn split_partition_covers(
  start : Int32,
  mid : Int32,
  stop : Int32,
) -> Int32 where {
  proof_require: start >= 0 && start <= mid && mid <= stop,
  proof_ensure: r => r == stop - start && valid_split_cover(start, mid, stop),
} {
  mid - start + (stop - mid)
}
