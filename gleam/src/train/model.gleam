//// Pure train domain model: plans, state files, summaries, and attendance rules.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub const ex_tempfail = 75

pub const heartbeat_fresh_secs = 60

pub const watch_fresh_secs = 14_400

pub const needs_user_fresh_secs = 86_400

pub type Status {
  Pending
  Live
  Done
  Fail
  NeedsUser
  Skipped
}

pub type Step {
  Step(key: String, label: String, command: String)
}

pub type Mark {
  Mark(status: Status, detail: String)
}

pub type View {
  View(
    id: String,
    title: String,
    steps: List(Step),
    marks: List(Mark),
    runner_gone: Bool,
    dir_mtime: Int,
    heartbeat_age: Option(Int),
  )
}

pub fn status_to_string(status: Status) -> String {
  case status {
    Pending -> "pending"
    Live -> "live"
    Done -> "done"
    Fail -> "fail"
    NeedsUser -> "needs-user"
    Skipped -> "skipped"
  }
}

pub fn parse_status(raw: String) -> Result(Status, Nil) {
  case raw {
    "pending" -> Ok(Pending)
    "live" -> Ok(Live)
    "done" -> Ok(Done)
    "fail" -> Ok(Fail)
    "needs-user" -> Ok(NeedsUser)
    "skipped" -> Ok(Skipped)
    _ -> Error(Nil)
  }
}

pub fn is_finished(status: Status) -> Bool {
  case status {
    Done | Skipped -> True
    _ -> False
  }
}

pub fn reeds_kind(status: Status) -> String {
  case status {
    Done -> "done"
    NeedsUser -> "needs-user"
    _ -> "status"
  }
}

pub fn clean(text: String, limit: Int) -> String {
  text
  |> string.replace("\n", " ")
  |> string.replace("\r", " ")
  |> string.replace("\t", " ")
  |> string.split(" ")
  |> list.filter(fn(s) { s != "" })
  |> string.join(" ")
  |> string.replace("|", " ")
  |> string.slice(0, limit)
}

/// Valid train id: lowercase kebab-case [a-z0-9][a-z0-9-]* (becomes a reeds topic segment).
pub fn valid_id(id: String) -> Bool {
  case string.to_graphemes(id) {
    [] -> False
    [first, ..rest] ->
      is_alnum_lower(first)
      && list.all(rest, fn(c) { is_alnum_lower(c) || c == "-" })
  }
}

fn is_alnum_lower(ch: String) -> Bool {
  string.contains("abcdefghijklmnopqrstuvwxyz0123456789", ch)
}

pub fn parse_plan(text: String, source: String) -> Result(List(Step), String) {
  let lines =
    string.split(text, "\n") |> list.index_map(fn(l, i) { #(i + 1, l) })
  use steps <- result.try(
    list.try_fold(lines, [], fn(acc, pair) {
      let #(n, line) = pair
      let trimmed = string.trim(line)
      case trimmed == "" || string.starts_with(trimmed, "#") {
        True -> Ok(acc)
        False ->
          case split_three(line, "|") {
            Ok(#(key, label, cmd)) ->
              Ok([Step(string.trim(key), string.trim(label), cmd), ..acc])
            Error(Nil) ->
              Error(
                source
                <> ":"
                <> int.to_string(n)
                <> ": expected key|label|command, got: "
                <> line,
              )
          }
      }
    }),
  )
  let ordered = list.reverse(steps)
  let keys = list.map(ordered, fn(s) { s.key })
  case list.length(list.unique(keys)) == list.length(keys) {
    True -> Ok(ordered)
    False -> Error(source <> ": duplicate step keys")
  }
}

pub fn parse_state(
  text: String,
  source: String,
) -> Result(List(#(String, Mark)), String) {
  let lines =
    string.split(text, "\n")
    |> list.index_map(fn(l, i) { #(i + 1, l) })
    |> list.filter(fn(pair) { string.trim(pair.1) != "" })
  use entries <- result.try(
    list.try_fold(lines, [], fn(acc, pair) {
      let #(n, line) = pair
      case split_three(line, "|") {
        Ok(#(key, status_str, detail)) ->
          case parse_status(status_str) {
            Ok(status) -> Ok([#(key, Mark(status, detail)), ..acc])
            Error(Nil) ->
              Error(
                source
                <> ":"
                <> int.to_string(n)
                <> ": expected key|status|detail, got: "
                <> line,
              )
          }
        Error(Nil) ->
          Error(
            source
            <> ":"
            <> int.to_string(n)
            <> ": expected key|status|detail, got: "
            <> line,
          )
      }
    }),
  )
  Ok(list.reverse(entries))
}

pub fn render_state(entries: List(#(String, Mark))) -> String {
  entries
  |> list.map(fn(pair) {
    let #(key, mark) = pair
    key <> "|" <> status_to_string(mark.status) <> "|" <> mark.detail <> "\n"
  })
  |> string.concat
}

pub fn format_summary(
  id: String,
  steps: List(Step),
  entries: List(#(String, Mark)),
) -> String {
  let done = list.count(entries, fn(pair) { is_finished({ pair.1 }.status) })
  let total = list.length(entries)
  let current =
    list.find(entries, fn(pair) {
      let s = { pair.1 }.status
      !is_finished(s) && s != Pending
    })
  let #(marker, current_key) = case total > 0 && done == total {
    True -> #("[done]", None)
    False ->
      case current {
        Ok(#(k, Mark(Live, _))) -> #("[live]", Some(k))
        Ok(#(k, Mark(Fail, _))) -> #("[FAIL]", Some(k))
        Ok(#(k, Mark(NeedsUser, _))) -> #("[user]", Some(k))
        _ -> #("[....]", None)
      }
  }
  let labels: Dict(String, String) =
    list.map(steps, fn(s) { #(s.key, s.label) }) |> dict.from_list
  let label = case current_key {
    Some(k) -> dict.get(labels, k) |> result.unwrap("")
    None -> ""
  }
  let base =
    id
    <> " "
    <> int.to_string(done)
    <> "/"
    <> int.to_string(total)
    <> " "
    <> marker
  case label {
    "" -> base
    l -> base <> " " <> l
  }
}

pub fn is_complete(view: View) -> Bool {
  view.steps != [] && list.all(view.marks, fn(m) { is_finished(m.status) })
}

pub fn attended(view: View, now_sec: Int) -> Bool {
  case view.heartbeat_age {
    Some(age) if age < heartbeat_fresh_secs -> True
    _ -> {
      let idle = now_sec - view.dir_mtime
      let waiting = list.any(view.marks, fn(m) { m.status == NeedsUser })
      let limit = case waiting {
        True -> needs_user_fresh_secs
        False -> watch_fresh_secs
      }
      idle < limit
    }
  }
}

pub fn status_for_exit(code: Int) -> Status {
  case code {
    0 -> Done
    c if c == ex_tempfail -> NeedsUser
    _ -> Fail
  }
}

fn split_three(
  text: String,
  sep: String,
) -> Result(#(String, String, String), Nil) {
  case string.split_once(text, sep) {
    Ok(#(a, rest)) ->
      case string.split_once(rest, sep) {
        Ok(#(b, c)) -> Ok(#(a, b, c))
        Error(Nil) -> Error(Nil)
      }
    Error(Nil) -> Error(Nil)
  }
}
