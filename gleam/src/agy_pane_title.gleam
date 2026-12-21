//// agy-pane-title: Antigravity CLI lifecycle hook for clean, intent-aware tmux pane titles.

import agy_title
import dots/env
import dots/proc
import envoy
import gleam/dynamic/decode
import gleam/io
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/string
import simplifile

const max_len = 38

pub type HookPayload {
  HookPayload(event: String, last_user_input: String, cwd: String)
}

pub fn main() -> Nil {
  let raw = string.trim(proc.read_stdin())
  let payload = case raw {
    "" -> HookPayload("", "", "")
    _ ->
      case parse_payload(raw) {
        Ok(p) -> p
        Error(Nil) -> HookPayload("", "", "")
      }
  }
  let title = format_title(payload)
  let bin = pane_title_bin()
  let _ = proc.run_status_timeout(bin, [title], 2000)
  io.println("{}")
}

fn pane_title_bin() -> String {
  case envoy.get("DOTS_BIN_DIR") {
    Ok(dir) if dir != "" -> {
      let candidate = dir <> "/pane-title"
      case simplifile.is_file(candidate) {
        Ok(True) -> candidate
        _ -> "pane-title"
      }
    }
    _ -> "pane-title"
  }
}

pub fn parse_payload(raw: String) -> Result(HookPayload, Nil) {
  let decoder = {
    use event <- decode.optional_field(
      "hookEventName",
      None,
      decode.optional(decode.string),
    )
    use input <- decode.optional_field(
      "lastUserInput",
      None,
      decode.optional(decode.string),
    )
    use cwd <- decode.optional_field(
      "cwd",
      None,
      decode.optional(decode.string),
    )
    decode.success(HookPayload(
      option.unwrap(event, ""),
      option.unwrap(input, ""),
      option.unwrap(cwd, ""),
    ))
  }
  case json.parse(raw, decoder) {
    Ok(p) -> Ok(p)
    Error(_) -> Error(Nil)
  }
}

pub fn format_title(payload: HookPayload) -> String {
  let intent = case clean_intent(payload.last_user_input) {
    "" -> env.base_name(payload.cwd)
    clean -> clean
  }
  let icon = case payload.event {
    "Stop" -> "✓"
    _ -> "●"
  }
  case intent {
    "" -> "agy " <> icon
    _ -> "agy " <> icon <> " " <> intent
  }
}

pub fn clean_intent(text: String) -> String {
  let lines =
    text
    |> string.trim
    |> string.split("\n")
    |> list.map(string.trim)
    |> list.filter(fn(ln) { ln != "" })
  case pick_line(lines) {
    "" -> ""
    picked ->
      picked
      |> agy_title.collapse_spaces
      |> shorten_urls
      |> strip_fillers(3)
      |> trim_trailing_punct
      |> agy_title.truncate_ellipsis(max_len)
  }
}

fn pick_line(lines: List(String)) -> String {
  case lines {
    [] -> ""
    [first, ..] ->
      case is_log_prefix(first) {
        False -> first
        True ->
          lines
          |> list.reverse
          |> list.find(fn(ln) {
            !is_short_log_prefix(ln) && string.length(ln) > 4
          })
          |> fn(res) {
            case res {
              Ok(ln) -> ln
              Error(Nil) -> ""
            }
          }
      }
  }
}

fn is_log_prefix(line: String) -> Bool {
  is_short_log_prefix(line)
  || string.starts_with(line, "Error")
  || string.starts_with(line, "Traceback")
}

fn is_short_log_prefix(line: String) -> Bool {
  string.starts_with(line, "[")
  || string.starts_with(line, "===")
  || string.starts_with(line, "---")
  || string.starts_with(line, "{")
}

fn shorten_urls(text: String) -> String {
  text
  |> string.split(" ")
  |> list.map(shorten_url_token)
  |> string.join(" ")
}

fn shorten_url_token(token: String) -> String {
  let #(lead, rest) = peel_prefix(token, ["(", "[", "<", "\"", "'"])
  let #(core, trail) =
    peel_suffix(rest, [")", "]", ">", "\"", "'", ",", ".", "?", "!"])
  case
    string.starts_with(core, "http://") || string.starts_with(core, "https://")
  {
    True -> lead <> env.base_name(core) <> trail
    False -> token
  }
}

fn peel_prefix(text: String, chars: List(String)) -> #(String, String) {
  case list.find(chars, string.starts_with(text, _)) {
    Ok(ch) -> #(ch, string.drop_start(text, 1))
    Error(Nil) -> #("", text)
  }
}

fn peel_suffix(text: String, chars: List(String)) -> #(String, String) {
  case list.find(chars, string.ends_with(text, _)) {
    Ok(ch) -> #(string.drop_end(text, 1), ch)
    Error(Nil) -> #(text, "")
  }
}

fn strip_fillers(text: String, remaining: Int) -> String {
  case remaining <= 0 {
    True -> text
    False -> {
      let next = strip_one_filler(text)
      case next == text {
        True -> text
        False -> strip_fillers(next, remaining - 1)
      }
    }
  }
}

fn strip_one_filler(text: String) -> String {
  let lower = string.lowercase(text)
  let prefixes = [
    "i would like to ",
    "i'd like to ",
    "i want to ",
    "can you ",
    "could you ",
    "would you ",
    "please ",
    "let's ",
    "lets ",
    "hey ",
    "hi ",
  ]
  case list.find(prefixes, string.starts_with(lower, _)) {
    Ok(prefix) ->
      string.drop_start(text, string.length(prefix)) |> string.trim_start
    Error(Nil) -> text
  }
}

fn trim_trailing_punct(text: String) -> String {
  case list.any(["?", ".", "!", ",", ":", ";"], string.ends_with(text, _)) {
    True -> trim_trailing_punct(string.drop_end(text, 1))
    False -> text
  }
}
