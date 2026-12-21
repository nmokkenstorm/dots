//// Held-play queue decisions, locked review.jsonl mutations, config.json allow/deny, and open_command.

import dots/atproto
import dots/env
import dots/proc
import dots/reeds
import envoy
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import simplifile
import teal_review/row.{type Row}

pub const reeds_topic = "teal.review"

pub type Decision {
  Decision(
    publish: List(Row),
    drop: List(Row),
    allow: List(String),
    deny: List(String),
  )
}

pub fn first_artist(r: Row) -> String {
  list.first(r.artists) |> result.unwrap("")
}

pub fn decide(rows: List(Row), approve: Bool, remember: Bool) -> Decision {
  let artists = case remember {
    True ->
      rows
      |> list.map(first_artist)
      |> list.filter(fn(name) { name != "" })
      |> list.unique
    False -> []
  }
  case approve {
    True -> Decision(publish: rows, drop: [], allow: artists, deny: [])
    False -> Decision(publish: [], drop: rows, allow: [], deny: artists)
  }
}

/// Replace `{url}` and expand leading `~/` in an open_command template.
pub fn open_command(
  template: List(String),
  url: String,
  home: String,
) -> List(String) {
  list.map(template, fn(part) {
    let filled = string.replace(part, "{url}", url)
    case string.starts_with(filled, "~/") {
      True -> home <> "/" <> string.drop_start(filled, 2)
      False -> filled
    }
  })
}

/// Extract `[review] open_command = [...]` from settings.toml (defaults to `["open", "{url}"]`).
pub fn parse_open_command(toml_text: String) -> List(String) {
  let default = ["open", "{url}"]
  let lines = string.split(toml_text, "\n") |> list.map(string.trim)
  case find_review_open_line(lines, False) {
    None -> default
    Some(value) ->
      case json.parse(value, list_string_decoder()) {
        Ok(parts) ->
          case list.contains(parts, "{url}") {
            True -> parts
            False -> default
          }
        Error(_) -> default
      }
  }
}

fn find_review_open_line(
  lines: List(String),
  in_review: Bool,
) -> option.Option(String) {
  case lines {
    [] -> None
    [line, ..rest] ->
      case string.starts_with(line, "[") && string.ends_with(line, "]") {
        True -> find_review_open_line(rest, line == "[review]")
        False ->
          case in_review && string.starts_with(line, "open_command") {
            True ->
              case string.split_once(line, "=") {
                Ok(#(_, rhs)) -> Some(string.trim(rhs))
                Error(Nil) -> None
              }
            False -> find_review_open_line(rest, in_review)
          }
      }
  }
}

fn list_string_decoder() -> decode.Decoder(List(String)) {
  decode.list(decode.string)
}

pub fn load_open_command() -> List(String) {
  let home = envoy.get("HOME") |> result.unwrap("")
  let path =
    envoy.get("TEAL_NOW_SETTINGS")
    |> result.unwrap(home <> "/.config/teal-now/settings.toml")
  case simplifile.read(path) {
    Ok(text) -> parse_open_command(text)
    Error(_) -> ["open", "{url}"]
  }
}

pub fn open_url(url: String) -> Result(String, String) {
  let home = envoy.get("HOME") |> result.unwrap("")
  case open_command(load_open_command(), url, home) {
    [exe, ..args] ->
      case proc.spawn_detached(exe, args) {
        Ok(Nil) -> Ok("opened " <> url)
        Error(err) -> Error("open failed: " <> err)
      }
    [] -> Error("open_command is empty")
  }
}

/// Remove decided rows from review.jsonl under lock, nudge reeds, and return outcome summary.
pub fn carry_out(
  state_dir: String,
  decision: Decision,
  publish: fn(Row) -> Result(Nil, String),
  remember: fn(String, List(String)) -> Nil,
) -> String {
  let failed =
    list.filter_map(decision.publish, fn(r) {
      case publish(r) {
        Ok(Nil) -> Error(Nil)
        Error(reason) -> Ok(#(r, reason))
      }
    })
  let failed_lines = list.map(failed, fn(pair) { pair.0.line })
  let done =
    list.append(decision.publish, decision.drop)
    |> list.filter(fn(r) { !list.contains(failed_lines, r.line) })
  case decision.allow {
    [] -> Nil
    names -> remember("allow", names)
  }
  case decision.deny {
    [] -> Nil
    names -> remember("deny", names)
  }
  let queue_err = case remove_rows(state_dir, done) {
    Ok(_) -> ""
    Error(err) -> ", failed to update queue (" <> err <> ")"
  }
  let verb = case decision.publish {
    [] -> "rejected"
    _ -> "approved"
  }
  let base = verb <> " " <> int.to_string(list.length(done))
  case failed {
    [] -> base <> queue_err
    [#(_, reason), ..] ->
      base
      <> ", "
      <> int.to_string(list.length(failed))
      <> " failed to publish ("
      <> reason
      <> ")"
      <> queue_err
  }
}

pub fn remove_rows(state_dir: String, gone: List(Row)) -> Result(Int, String) {
  let gone_lines = list.map(gone, fn(r) { r.line })
  let path = state_dir <> "/review.jsonl"
  let outcome =
    proc.with_lock(state_dir, fn() {
      let existing = read_raw_lines(path)
      let kept =
        list.filter(existing, fn(line) { !list.contains(gone_lines, line) })
      let body = case kept {
        [] -> ""
        _ -> string.join(kept, "\n") <> "\n"
      }
      use _ <- result.try(proc.atomic_write(path, body))
      Ok(list.length(kept))
    })
  case outcome {
    Ok(count) -> {
      reeds_nudge(count)
      Ok(count)
    }
    Error(err) -> Error(err)
  }
}

/// Attach originUri to a held row in review.jsonl under lock (no-op if already set or row removed).
pub fn attach_origin(state_dir: String, target: Row, url: String) -> Bool {
  case proc.json_set_record_origin(target.line, url) {
    Error(Nil) -> False
    Ok(updated_line) -> {
      let path = state_dir <> "/review.jsonl"
      let outcome =
        proc.with_lock(state_dir, fn() {
          let existing = read_raw_lines(path)
          let #(next, changed) =
            replace_first(existing, target.line, updated_line)
          case changed {
            False -> Ok(False)
            True -> {
              use _ <- result.try(proc.atomic_write(
                path,
                string.join(next, "\n") <> "\n",
              ))
              Ok(True)
            }
          }
        })
      result.unwrap(outcome, False)
    }
  }
}

pub fn oauth_session_path() -> String {
  let home = envoy.get("HOME") |> result.unwrap("")
  envoy.get("TEAL_NOW_OAUTH")
  |> result.unwrap(home <> "/.config/teal-now/oauth.json")
}

/// Publish a held play record to teal.fm: uses native ATProto OAuth when logged in, else falls back to `goat`.
pub fn publish_play(r: Row) -> Result(Nil, String) {
  let oauth_path = oauth_session_path()
  case simplifile.is_file(oauth_path) {
    Ok(True) ->
      case proc.json_extract_record(r.line) {
        Error(Nil) -> Error("missing record payload in held row")
        Ok(record_json) ->
          atproto.create_record(oauth_path, "fm.teal.feed.play", record_json)
          |> result.replace(Nil)
      }
    _ -> publish_via_goat(r)
  }
}

/// Publish a held play record to teal.fm via `goat record create --no-validate`.
pub fn publish_via_goat(r: Row) -> Result(Nil, String) {
  case proc.json_extract_record(r.line) {
    Error(Nil) -> Error("missing record payload in held row")
    Ok(record_json) -> {
      let file =
        env.temp_dir()
        <> "/teal-review-play-"
        <> proc.pid()
        <> "-"
        <> int.to_string(int.absolute_value(unique()))
        <> ".json"
      let outcome = case simplifile.write(file, record_json) {
        Error(err) -> Error(simplifile.describe_error(err))
        Ok(Nil) -> {
          let sh_args = [
            "-c",
            "file=\"$1\"; shift; exec goat \"$@\" < \"$file\"",
            "_",
            file,
            "record",
            "create",
            "--no-validate",
          ]
          case proc.run("sh", sh_args) {
            #(0, _) -> Ok(Nil)
            #(code, out) ->
              Error(
                "goat exited "
                <> int.to_string(code)
                <> case string.trim(out) {
                  "" -> ""
                  msg -> ": " <> msg
                },
              )
          }
        }
      }
      let _ = simplifile.delete(file)
      outcome
    }
  }
}

/// Update `allow` or `deny` in ~/.config/teal-now/config.json atomically.
pub fn remember_artists(list_name: String, artists: List(String)) -> Nil {
  let home = envoy.get("HOME") |> result.unwrap("")
  let path =
    envoy.get("TEAL_NOW_CONFIG")
    |> result.unwrap(home <> "/.config/teal-now/config.json")
  let current = simplifile.read(path) |> result.unwrap("{}")
  let updated = proc.json_update_list(current, list_name, artists)
  let _ = proc.atomic_write(path, updated)
  Nil
}

pub fn reeds_nudge(count: Int) -> Nil {
  let msg = case count {
    0 -> "review queue empty"
    n -> int.to_string(n) <> " teal plays held for review"
  }
  let body =
    json.object([#("held", json.int(count)), #("msg", json.string(msg))])
    |> json.to_string
  let kind = case count > 0 {
    True -> "needs-user"
    False -> "done"
  }
  reeds.publish(reeds_topic, body, kind, "teal-now")
}

fn read_raw_lines(path: String) -> List(String) {
  simplifile.read(path)
  |> result.unwrap("")
  |> string.split("\n")
  |> list.filter(fn(l) { string.trim(l) != "" })
}

fn replace_first(
  lines: List(String),
  target: String,
  replacement: String,
) -> #(List(String), Bool) {
  case lines {
    [] -> #([], False)
    [first, ..rest] if first == target -> #([replacement, ..rest], True)
    [first, ..rest] -> {
      let #(tail, changed) = replace_first(rest, target, replacement)
      #([first, ..tail], changed)
    }
  }
}

@external(erlang, "erlang", "unique_integer")
fn unique() -> Int
