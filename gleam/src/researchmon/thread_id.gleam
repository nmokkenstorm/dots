//// A Codex thread UUID, canonicalised once so it is safe to use as a file name.

import gleam/list
import gleam/string

pub opaque type ThreadId {
  ThreadId(String)
}

/// Accepts the spellings Python's `uuid.UUID` did (any case, braces, `urn:uuid:`, no hyphens) and nothing else.
pub fn parse(input: String) -> Result(ThreadId, Nil) {
  let hex =
    input
    |> string.trim
    |> string.lowercase
    |> strip_prefix("urn:uuid:")
    |> string.replace("{", "")
    |> string.replace("}", "")
    |> string.replace("-", "")
  case string.length(hex) == 32 && list.all(string.to_graphemes(hex), is_hex) {
    True -> Ok(ThreadId(canonical(hex)))
    False -> Error(Nil)
  }
}

pub fn to_string(id: ThreadId) -> String {
  let ThreadId(value) = id
  value
}

fn strip_prefix(text: String, prefix: String) -> String {
  case string.starts_with(text, prefix) {
    True -> string.drop_start(text, string.length(prefix))
    False -> text
  }
}

fn is_hex(grapheme: String) -> Bool {
  string.contains("0123456789abcdef", grapheme)
}

fn canonical(hex: String) -> String {
  [#(0, 8), #(8, 4), #(12, 4), #(16, 4), #(20, 12)]
  |> list.map(fn(span) { string.slice(hex, span.0, span.1) })
  |> string.join("-")
}
