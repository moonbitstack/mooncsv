// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn object_of(entries : Array[(String, Json)]) -> Json {
  let map : Map[String, Json] = Map([])
  for entry in entries {
    map[entry.0] = entry.1
  }
  Json::object(map)
}

///|
fn get_string(
  map : Map[String, Json],
  key : String,
  fallback : String,
) -> String {
  match map.get(key) {
    Some(value) => if value is String(text) { text } else { fallback }
    None => fallback
  }
}

///|
fn get_bool(map : Map[String, Json], key : String, fallback : Bool) -> Bool {
  match map.get(key) {
    Some(value) =>
      if value is True {
        true
      } else if value is False {
        false
      } else {
        fallback
      }
    None => fallback
  }
}

///|
fn get_int32(map : Map[String, Json], key : String, fallback : Int32) -> Int32 {
  match map.get(key) {
    Some(value) =>
      if value is Number(number, ..) {
        if number.is_finite() {
          number.to_int()
        } else {
          fallback
        }
      } else {
        fallback
      }
    None => fallback
  }
}

///|
fn single_byte(text : String, label : String) -> Byte raise @csv.Refused {
  let raw = @utf8.encode(text)
  if raw.length() != 1 || raw[0] >= 0x80 {
    raise @csv.InvalidDialect("\{label} must be exactly one ASCII byte")
  }
  raw[0]
}

///|
fn byte_patch(
  map : Map[String, Json],
  key : String,
) -> Byte?? raise @csv.Refused {
  match map.get(key) {
    Some(value) =>
      if value is String(text) {
        if text.is_empty() {
          Some(None)
        } else {
          Some(Some(single_byte(text, key)))
        }
      } else {
        Some(None)
      }
    None => None
  }
}

///|
fn quote_style_of(name : String) -> @csv.QuoteStyle raise @csv.Refused {
  match name {
    "necessary" => @csv.Necessary
    "always" => @csv.Always
    "non_numeric" => @csv.NonNumeric
    "never" => @csv.Never
    _ => raise @csv.InvalidDialect("unknown quote style: \{name}")
  }
}

///|
fn terminator_of(name : String) -> @csv.Terminator raise @csv.Refused {
  match name {
    "lf" => @csv.Lf
    "crlf" => @csv.CrLf
    _ => raise @csv.InvalidDialect("unknown terminator: \{name}")
  }
}

///|
fn options_map(options : String) -> Map[String, Json] raise @csv.Refused {
  let parsed = @json.parse(options) catch {
    _ => raise @csv.InvalidDialect("options are not valid JSON")
  }
  if parsed is Object(map) {
    map
  } else {
    raise @csv.InvalidDialect("options must be a JSON object")
  }
}

///|
fn preset_of(name : String) -> @csv.Dialect raise @csv.Refused {
  match name {
    "csv" => @csv.Dialect::csv()
    "tsv" => @csv.Dialect::tsv()
    "excel" => @csv.Dialect::excel()
    "unix" => @csv.Dialect::unix()
    _ => raise @csv.InvalidDialect("unknown dialect preset: \{name}")
  }
}

///|
fn dialect_from_options(options : String) -> @csv.Dialect raise @csv.Refused {
  let map = options_map(options)
  let base = preset_of(get_string(map, "preset", "csv"))
  let patch : @csv.DialectPatch = {
    delimiter: match map.get("delimiter") {
      Some(_) =>
        Some(single_byte(get_string(map, "delimiter", ""), "delimiter"))
      None => None
    },
    quote: match map.get("quote") {
      Some(_) => Some(single_byte(get_string(map, "quote", ""), "quote"))
      None => None
    },
    escape: byte_patch(map, "escape"),
    double_quote: match map.get("double_quote") {
      Some(_) => Some(get_bool(map, "double_quote", true))
      None => None
    },
    comment: byte_patch(map, "comment"),
    trim_whitespace: match map.get("trim_whitespace") {
      Some(_) => Some(get_bool(map, "trim_whitespace", false))
      None => None
    },
    flexible_arity: match map.get("flexible_arity") {
      Some(_) => Some(get_bool(map, "flexible_arity", false))
      None => None
    },
    has_header: match map.get("has_header") {
      Some(_) => Some(get_bool(map, "has_header", true))
      None => None
    },
    quote_style: match map.get("quote_style") {
      Some(_) =>
        Some(quote_style_of(get_string(map, "quote_style", "necessary")))
      None => None
    },
    terminator: match map.get("terminator") {
      Some(_) => Some(terminator_of(get_string(map, "terminator", "lf")))
      None => None
    },
    max_field_bytes: match map.get("max_field_bytes") {
      Some(_) => Some(get_int32(map, "max_field_bytes", 16777216))
      None => None
    },
    max_record_bytes: match map.get("max_record_bytes") {
      Some(_) => Some(get_int32(map, "max_record_bytes", 67108864))
      None => None
    },
    max_fields: match map.get("max_fields") {
      Some(_) => Some(get_int32(map, "max_fields", 65536))
      None => None
    },
    bom: match map.get("bom") {
      Some(_) => Some(get_bool(map, "bom", false))
      None => None
    },
    skip_blank_lines: match map.get("skip_blank_lines") {
      Some(_) => Some(get_bool(map, "skip_blank_lines", true))
      None => None
    },
  }
  base.merge(patch)
}

///|
fn put_int(map : Map[String, Json], key : String, value : Int32) -> Unit {
  map[key] = Json::number(value.to_double())
}

///|
fn error_payload(error : @csv.Refused, line_hint : Int32?) -> Json {
  let map : Map[String, Json] = Map([])
  map["ok"] = Json::boolean(false)
  let info : Map[String, Json] = Map([])
  match error {
    @csv.UnterminatedQuote(line~, col~) => {
      info["code"] = Json::string("UnterminatedQuote")
      put_int(info, "line", line)
      put_int(info, "col", col)
    }
    @csv.BareQuote(line~, col~) => {
      info["code"] = Json::string("BareQuote")
      put_int(info, "line", line)
      put_int(info, "col", col)
    }
    @csv.ArityMismatch(line~, expected~, got~) => {
      info["code"] = Json::string("ArityMismatch")
      put_int(info, "line", line)
      put_int(info, "expected", expected)
      put_int(info, "got", got)
    }
    @csv.InvalidUtf8(line~, field~) => {
      info["code"] = Json::string("InvalidUtf8")
      put_int(info, "line", line)
      put_int(info, "field", field)
    }
    @csv.InvalidDialect(detail) => {
      info["code"] = Json::string("InvalidDialect")
      info["detail"] = Json::string(detail)
    }
    @csv.Exceeded(kind~, limit~, got~) => {
      info["code"] = Json::string("Exceeded")
      info["kind"] = Json::string(kind)
      put_int(info, "limit", limit)
      put_int(info, "got", got)
    }
  }
  match line_hint {
    Some(line) =>
      match info.get("line") {
        Some(_) => ()
        None => put_int(info, "line", line)
      }
    None => ()
  }
  info["message"] = Json::string("\{error}")
  map["error"] = Json::object(info)
  Json::object(map)
}

///|
fn error_json(error : @csv.Refused, line_hint : Int32?) -> String {
  error_payload(error, line_hint).stringify()
}

///|
fn record_json(
  record : @csv.ByteRecord,
) -> (Json, @csv.StringRecord) raise @csv.Refused {
  let text_record = record.to_string_record()
  let fields : Array[Json] = []
  for field in text_record.fields() {
    fields.push(Json::string(field))
  }
  let spans : Array[Json] = []
  let mut offset = 0
  for i in 0..<record.length() {
    let len = match record.get(i) {
      Some(view) => view.length()
      None => 0
    }
    let span : Array[Json] = [
      Json::number(offset.to_double()),
      Json::number(len.to_double()),
    ]
    spans.push(Json::array(span))
    offset = offset + len
  }
  let json = object_of([
    ("line", Json::number(record.line().to_double())),
    ("fields", Json::array(fields)),
    ("spans", Json::array(spans)),
    ("packed_bytes", Json::number(offset.to_double())),
  ])
  (json, text_record)
}

///|
fn is_integer_text(text : String) -> Bool {
  if text.is_empty() {
    return false
  }
  let mut seen_digit = false
  let mut index = 0
  for c in text {
    if index == 0 && (c == '+' || c == '-') {
      ()
    } else if c >= '0' && c <= '9' {
      seen_digit = true
    } else {
      return false
    }
    index = index + 1
  }
  seen_digit
}

///|
fn is_decimal_text(text : String) -> Bool {
  if text.is_empty() {
    return false
  }
  let mut seen_digit = false
  let mut dots = 0
  let mut index = 0
  for c in text {
    if index == 0 && (c == '+' || c == '-') {
      ()
    } else if c >= '0' && c <= '9' {
      seen_digit = true
    } else if c == '.' {
      dots = dots + 1
      if dots > 1 {
        return false
      }
    } else {
      return false
    }
    index = index + 1
  }
  seen_digit
}

///|
fn is_bool_text(text : String) -> Bool {
  let lower = text.to_lower()
  lower == "true" || lower == "false"
}

///|
fn is_date_text(text : String) -> Bool {
  if text.length() != 10 {
    return false
  }
  let mut index = 0
  for c in text {
    if index == 4 || index == 7 {
      if c != '-' {
        return false
      }
    } else if c < '0' || c > '9' {
      return false
    }
    index = index + 1
  }
  true
}

///|
fn probe_column(rows : Array[@csv.StringRecord], column : Int32) -> String {
  let mut any = false
  let mut all_int = true
  let mut all_decimal = true
  let mut all_bool = true
  let mut all_date = true
  for row in rows {
    match row.get(column) {
      Some(value) =>
        if !value.is_empty() {
          any = true
          if !is_integer_text(value) {
            all_int = false
          }
          if !is_decimal_text(value) {
            all_decimal = false
          }
          if !is_bool_text(value) {
            all_bool = false
          }
          if !is_date_text(value) {
            all_date = false
          }
        }
      None => ()
    }
  }
  if !any {
    "empty"
  } else if all_int {
    "int"
  } else if all_decimal {
    "decimal"
  } else if all_bool {
    "bool"
  } else if all_date {
    "date"
  } else {
    "text"
  }
}

///|
fn parse_result(
  input_bytes : Int32,
  header : @csv.ByteRecord?,
  rows : Array[@csv.ByteRecord],
) -> Json raise @csv.Refused {
  let text_rows : Array[@csv.StringRecord] = []
  let row_json : Array[Json] = []
  let mut total_fields = 0
  let mut max_width = 0
  let header_json = match header {
    Some(record) => {
      let (json, text) = record_json(record)
      total_fields = total_fields + text.length()
      if text.length() > max_width {
        max_width = text.length()
      }
      json
    }
    None => Json::null()
  }
  for record in rows {
    let (json, text) = record_json(record)
    text_rows.push(text)
    row_json.push(json)
    total_fields = total_fields + text.length()
    if text.length() > max_width {
      max_width = text.length()
    }
  }
  let types : Array[Json] = []
  for column in 0..<max_width {
    types.push(Json::string(probe_column(text_rows, column)))
  }
  let record_count = match header {
    Some(_) => rows.length() + 1
    None => rows.length()
  }
  let stats = object_of([
    ("bytes", Json::number(input_bytes.to_double())),
    ("records", Json::number(record_count.to_double())),
    ("rows", Json::number(rows.length().to_double())),
    ("fields", Json::number(total_fields.to_double())),
    ("columns", Json::number(max_width.to_double())),
  ])
  object_of([
    ("ok", Json::boolean(true)),
    ("headers", header_json),
    ("rows", Json::array(row_json)),
    ("types", Json::array(types)),
    ("stats", stats),
  ])
}

///|
/// Parse `text` under the dialect described by the JSON `options`, returning a
/// JSON envelope with header, packed row views (line, fields, byte spans),
/// probed column types, totals, or a `Refused` variant with its position.
#export_name("parse")
pub fn parse(text : String, options : String) -> String {
  try {
    let dialect = dialect_from_options(options)
    let raw = @utf8.encode(text)
    let reader = @csv.StreamReader::new(dialect~)
    try {
      let rows = reader.push(raw[:])
      match reader.finish() {
        Some(last) => rows.push(last)
        None => ()
      }
      parse_result(raw.length(), reader.headers(), rows).stringify()
    } catch {
      error => error_json(error, Some(reader.line()))
    }
  } catch {
    error => error_json(error, None)
  }
}

///|
fn write_patch(
  dialect : @csv.Dialect,
  write_options : String,
) -> @csv.Dialect raise @csv.Refused {
  let map = options_map(write_options)
  let patch : @csv.DialectPatch = {
    ..@csv.DialectPatch::empty(),
    quote_style: match map.get("quote_style") {
      Some(_) =>
        Some(quote_style_of(get_string(map, "quote_style", "necessary")))
      None => None
    },
    terminator: match map.get("terminator") {
      Some(_) => Some(terminator_of(get_string(map, "terminator", "lf")))
      None => None
    },
  }
  dialect.merge(patch)
}

///|
/// Parse `text` with the read dialect and write it back with the writer's
/// quoting style and record terminator, both compiled from this library.
#export_name("rewrite")
pub fn rewrite(
  text : String,
  read_options : String,
  write_options : String,
) -> String {
  try {
    let dialect = dialect_from_options(read_options)
    let writer_dialect = write_patch(dialect, write_options)
    let (header, rows) = @csv.parse_string(text, dialect~)
    let writer = @csv.Writer::new(dialect=writer_dialect)
    match header {
      Some(record) => writer.write_fields(record.fields())
      None => ()
    }
    for row in rows {
      writer.write_fields(row.fields())
    }
    let json = object_of([
      ("ok", Json::boolean(true)),
      ("text", Json::string(writer.to_string())),
    ])
    json.stringify()
  } catch {
    error => error_json(error, None)
  }
}

///|
/// Feed `text` to `StreamReader::push` in `chunk_size` byte pieces and report
/// whether the rows and header equal one whole-slice pass.
#export_name("chunked")
pub fn chunked(text : String, options : String, chunk_size : Int32) -> String {
  try {
    let dialect = dialect_from_options(options)
    let raw = @utf8.encode(text)
    let whole = @csv.StreamReader::new(dialect~)
    let whole_rows = whole.push(raw[:])
    match whole.finish() {
      Some(last) => whole_rows.push(last)
      None => ()
    }
    let size = if chunk_size <= 0 { 1 } else { chunk_size }
    let split = @csv.StreamReader::new(dialect~)
    let split_rows : Array[@csv.ByteRecord] = []
    let emissions : Array[Json] = []
    let mut offset = 0
    while offset < raw.length() {
      let end = if offset + size > raw.length() {
        raw.length()
      } else {
        offset + size
      }
      let emitted = split.push(raw[offset:end])
      emissions.push(Json::number(emitted.length().to_double()))
      for record in emitted {
        split_rows.push(record)
      }
      offset = end
    }
    match split.finish() {
      Some(last) => split_rows.push(last)
      None => ()
    }
    let identical = whole.headers() == split.headers() &&
      whole_rows == split_rows
    let json = object_of([
      ("ok", Json::boolean(true)),
      ("chunk_size", Json::number(size.to_double())),
      ("chunks", Json::number(emissions.length().to_double())),
      ("emissions", Json::array(emissions)),
      ("rows", Json::number(split_rows.length().to_double())),
      ("identical", Json::boolean(identical)),
    ])
    json.stringify()
  } catch {
    error => error_json(error, None)
  }
}
