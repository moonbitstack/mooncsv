// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Why a CSV/TSV parse, configuration, or formatting operation was refused.
#derive(Eq, Debug)
pub(all) suberror Refused {
  UnterminatedQuote(line~ : Int32, col~ : Int32) // Quoted field reached EOF without a closing quote.
  BareQuote(line~ : Int32, col~ : Int32) // Unescaped quote appeared inside or after an unquoted section.
  ArityMismatch(line~ : Int32, expected~ : Int32, got~ : Int32) // Row field count did not match header/first row width.
  InvalidUtf8(line~ : Int32, field~ : Int32) // Field bytes failed strict UTF-8 decoding.
  InvalidDialect(String) // Dialect delimiter/quote/bounds or `QuoteStyle::Never` payload is invalid.
  Exceeded(kind~ : String, limit~ : Int32, got~ : Int32) // Streaming record/field count or byte limit exceeded in real time.
}

///|
pub impl Show for Refused with fn output(self, logger) {
  match self {
    UnterminatedQuote(line~, col~) =>
      logger.write_string("UnterminatedQuote(line=\{line}, col=\{col})")
    BareQuote(line~, col~) =>
      logger.write_string("BareQuote(line=\{line}, col=\{col})")
    ArityMismatch(line~, expected~, got~) =>
      logger.write_string(
        "ArityMismatch(line=\{line}, expected=\{expected}, got=\{got})",
      )
    InvalidUtf8(line~, field~) =>
      logger.write_string("InvalidUtf8(line=\{line}, field=\{field})")
    InvalidDialect(msg) => logger.write_string("InvalidDialect(\"\{msg}\")")
    Exceeded(kind~, limit~, got~) =>
      logger.write_string(
        "Exceeded(kind=\"\{kind}\", limit=\{limit}, got=\{got})",
      )
  }
}

///|
/// Quoting strategy used when emitting fields.
#derive(Eq, Debug)
pub(all) enum QuoteStyle {
  Necessary // Quote only when delimiter, quote, `\r`, or `\n` appears in the field.
  Always // Quote every emitted field.
  NonNumeric // Quote fields that do not parse as simple ASCII numbers.
  Never // Emit raw fields and refuse any field containing delimiter, quote, `\r`, or `\n`.
}

///|
pub impl Show for QuoteStyle with fn output(self, logger) {
  match self {
    Necessary => logger.write_string("Necessary")
    Always => logger.write_string("Always")
    NonNumeric => logger.write_string("NonNumeric")
    Never => logger.write_string("Never")
  }
}

///|
/// Line ending sequence emitted by `Writer`.
#derive(Eq, Debug)
pub(all) enum Terminator {
  Lf // Single `\n`.
  CrLf // RFC 4180 CRLF (`\r\n`).
}

///|
pub impl Show for Terminator with fn output(self, logger) {
  match self {
    Lf => logger.write_string("Lf")
    CrLf => logger.write_string("CrLf")
  }
}

///|
/// Delimiter, quoting, escaping, header, and real-time memory guard settings.
#derive(Eq, Debug)
pub(all) struct Dialect {
  delimiter : Byte
  quote : Byte
  escape : Byte?
  double_quote : Bool
  comment : Byte?
  trim_whitespace : Bool
  flexible_arity : Bool
  has_header : Bool
  quote_style : QuoteStyle
  terminator : Terminator
  max_field_bytes : Int32
  max_record_bytes : Int32
  max_fields : Int32
  bom : Bool
  skip_blank_lines : Bool
}

///|
/// Optional dialect overrides merged onto a base `Dialect` via `@moonknob`.
#derive(Eq, Debug)
pub(all) struct DialectPatch {
  delimiter : Byte?
  quote : Byte?
  escape : Byte??
  double_quote : Bool?
  comment : Byte??
  trim_whitespace : Bool?
  flexible_arity : Bool?
  has_header : Bool?
  quote_style : QuoteStyle?
  terminator : Terminator?
  max_field_bytes : Int32?
  max_record_bytes : Int32?
  max_fields : Int32?
  bom : Bool?
  skip_blank_lines : Bool?
}

///|
/// Empty `DialectPatch` overriding nothing.
pub fn DialectPatch::empty() -> DialectPatch {
  {
    delimiter: None,
    quote: None,
    escape: None,
    double_quote: None,
    comment: None,
    trim_whitespace: None,
    flexible_arity: None,
    has_header: None,
    quote_style: None,
    terminator: None,
    max_field_bytes: None,
    max_record_bytes: None,
    max_fields: None,
    bom: None,
    skip_blank_lines: None,
  }
}

///|
/// Standard comma-separated RFC 4180 dialect (`\n` output, header enabled).
pub fn Dialect::csv() -> Dialect {
  {
    delimiter: b',',
    quote: b'"',
    escape: None,
    double_quote: true,
    comment: None,
    trim_whitespace: false,
    flexible_arity: false,
    has_header: true,
    quote_style: Necessary,
    terminator: Lf,
    max_field_bytes: 16 * 1024 * 1024,
    max_record_bytes: 64 * 1024 * 1024,
    max_fields: 65536,
    bom: false,
    skip_blank_lines: true,
  }
}

///|
/// Standard tab-separated TSV dialect.
pub fn Dialect::tsv() -> Dialect {
  let d = Dialect::csv()
  { ..d, delimiter: b'\t', }
}

///|
/// Excel CSV dialect emitting `\r\n` CRLF records.
pub fn Dialect::excel() -> Dialect {
  let d = Dialect::csv()
  { ..d, terminator: CrLf, }
}

///|
/// Unix backslash-escaped dialect with flexible row widths.
pub fn Dialect::unix() -> Dialect {
  let d = Dialect::csv()
  { ..d, escape: Some(b'\\'), flexible_arity: true, }
}

///|
/// Validate delimiter, quote, comment, and resource ceiling invariants.
pub fn Dialect::validate(self : Dialect) -> Unit raise Refused {
  if self.delimiter == b'\r' || self.delimiter == b'\n' {
    raise InvalidDialect("delimiter cannot be CR or LF")
  }
  if self.quote == b'\r' || self.quote == b'\n' {
    raise InvalidDialect("quote byte cannot be CR or LF")
  }
  if self.delimiter == self.quote {
    raise InvalidDialect("delimiter and quote byte must differ")
  }
  match self.comment {
    Some(c) =>
      if c == self.delimiter || c == self.quote || c == b'\r' || c == b'\n' {
        raise InvalidDialect(
          "comment byte conflicts with delimiter, quote, or newline",
        )
      }
    None => ()
  }
  match self.escape {
    Some(e) =>
      if e == b'\r' || e == b'\n' || e == self.delimiter {
        raise InvalidDialect("escape byte conflicts with delimiter or newline")
      }
    None => ()
  }
  if self.max_field_bytes <= 0 ||
    self.max_record_bytes <= 0 ||
    self.max_fields <= 0 {
    raise InvalidDialect(
      "max_field_bytes, max_record_bytes, and max_fields must be positive",
    )
  }
  if self.max_field_bytes > self.max_record_bytes {
    raise InvalidDialect("max_field_bytes cannot exceed max_record_bytes")
  }
}

///|
/// Overlay `patch` fields onto `self` according to `@moonknob` precedence rules.
#callsite(autofill(loc))
pub fn Dialect::merge(
  self : Dialect,
  patch : DialectPatch,
  wins~ : @moonknob.Wins = Extra,
  on_clash~ : @moonknob.OnClash[Dialect] = Ignore,
  loc~ : SourceLoc,
) -> Dialect raise Refused {
  let m = @moonknob.Merge::new(wins)
  let candidate : Dialect = {
    delimiter: m.pick("delimiter", self.delimiter, patch.delimiter),
    quote: m.pick("quote", self.quote, patch.quote),
    escape: m.pick("escape", self.escape, patch.escape),
    double_quote: m.pick("double_quote", self.double_quote, patch.double_quote),
    comment: m.pick("comment", self.comment, patch.comment),
    trim_whitespace: m.pick(
      "trim_whitespace",
      self.trim_whitespace,
      patch.trim_whitespace,
    ),
    flexible_arity: m.pick(
      "flexible_arity",
      self.flexible_arity,
      patch.flexible_arity,
    ),
    has_header: m.pick("has_header", self.has_header, patch.has_header),
    quote_style: m.pick("quote_style", self.quote_style, patch.quote_style),
    terminator: m.pick("terminator", self.terminator, patch.terminator),
    max_field_bytes: m.pick(
      "max_field_bytes",
      self.max_field_bytes,
      patch.max_field_bytes,
    ),
    max_record_bytes: m.pick(
      "max_record_bytes",
      self.max_record_bytes,
      patch.max_record_bytes,
    ),
    max_fields: m.pick("max_fields", self.max_fields, patch.max_fields),
    bom: m.pick("bom", self.bom, patch.bom),
    skip_blank_lines: m.pick(
      "skip_blank_lines",
      self.skip_blank_lines,
      patch.skip_blank_lines,
    ),
  }
  let settled = m.settle(on_clash, self, candidate, "mooncsv.Dialect", loc~)
  settled.validate()
  settled
}

///|
/// Resolve a `Dialect` from `Preset < config < flat overrides` via `@moonknob` without building a `DialectPatch`.
#callsite(autofill(loc))
pub fn Dialect::resolve(
  self : Dialect,
  config? : DialectPatch,
  delimiter? : Byte,
  quote? : Byte,
  escape? : Byte?,
  double_quote? : Bool,
  comment? : Byte?,
  trim_whitespace? : Bool,
  flexible_arity? : Bool,
  has_header? : Bool,
  quote_style? : QuoteStyle,
  terminator? : Terminator,
  max_field_bytes? : Int32,
  max_record_bytes? : Int32,
  max_fields? : Int32,
  bom? : Bool,
  skip_blank_lines? : Bool,
  wins~ : @moonknob.Wins = Extra,
  on_clash~ : @moonknob.OnClash[Dialect] = Ignore,
  loc~ : SourceLoc,
) -> Dialect raise Refused {
  let mid = match config {
    Some(p) => self.merge(p, wins~, on_clash~, loc~)
    None => self
  }
  let flat : DialectPatch = {
    delimiter,
    quote,
    escape,
    double_quote,
    comment,
    trim_whitespace,
    flexible_arity,
    has_header,
    quote_style,
    terminator,
    max_field_bytes,
    max_record_bytes,
    max_fields,
    bom,
    skip_blank_lines,
  }
  mid.merge(flat, wins~, on_clash~, loc~)
}
