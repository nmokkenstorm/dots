//// IO boundary for teal-now: reading review.jsonl and running review subcommands.

import envoy
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import simplifile
import teal_review/input.{
  type Command, type Decision, Approve, Decide, Open, Quit, Reject,
}
import teal_review/queue.{type Item}
import teal_review/row.{type Row}
import teal_review/term

pub fn read_queue() -> List(Row) {
  let home = envoy.get("HOME") |> result.unwrap("")
  let state =
    envoy.get("TEAL_NOW_STATE")
    |> result.unwrap(home <> "/.local/state/teal-now")
  simplifile.read(state <> "/review.jsonl")
  |> result.unwrap("")
  |> row.parse_queue
}

pub fn carry_out(command: Command, item: Item) -> String {
  case command {
    Decide(decision) -> decide(queue.targets(item), decision)
    Open -> open_item(item)
    Quit -> ""
  }
}

pub fn decision_args(decision: Decision) -> List(String) {
  let #(verb, remember) = case decision {
    Approve(remember) -> #("approve", remember)
    Reject(remember) -> #("reject", remember)
  }
  case remember {
    True -> ["review", "decide", verb, "--remember"]
    False -> ["review", "decide", verb]
  }
}

fn open_item(item: Item) -> String {
  case queue.url_of(item) {
    Some(url) ->
      teal_now(["review", "open", url])
      |> result.replace("opened " <> url)
      |> unwrap_message
    None -> "nothing to open for this play"
  }
}

/// Rows travel as their original lines so teal-now removes exact rows even if appended since.
fn decide(rows: List(Row), decision: Decision) -> String {
  let file =
    temp_dir()
    <> "/teal-review-"
    <> int.to_string(int.absolute_value(unique()))
    <> ".json"
  let payload =
    "[" <> string.join(list.map(rows, fn(row) { row.line }), ",") <> "]"
  let outcome = case simplifile.write(file, payload) {
    Error(error) ->
      Error("could not stage the rows: " <> simplifile.describe_error(error))
    Ok(Nil) -> run_with_stdin(teal_now_bin(), decision_args(decision), file)
  }
  let _ = simplifile.delete(file)
  unwrap_message(outcome)
}

fn teal_now(args: List(String)) -> Result(String, String) {
  case term.run(teal_now_bin(), args) {
    #(0, output) -> Ok(string.trim(output))
    #(_, output) -> Error("teal-now: " <> string.trim(output))
  }
}

/// Pass binary, args, and stdin path via argv so shell quoting cannot break on special characters.
fn run_with_stdin(
  bin: String,
  args: List(String),
  stdin_file: String,
) -> Result(String, String) {
  let sh_args = [
    "-c",
    "file=\"$1\"; bin=\"$2\"; shift 2; exec \"$bin\" \"$@\" < \"$file\"",
    "_",
    stdin_file,
    bin,
    ..args
  ]
  case term.run("sh", sh_args) {
    #(0, output) -> Ok(string.trim(output))
    #(_, output) -> Error("teal-now: " <> string.trim(output))
  }
}

fn unwrap_message(outcome: Result(String, String)) -> String {
  case outcome {
    Ok(text) | Error(text) -> text
  }
}

fn teal_now_bin() -> String {
  envoy.get("TEAL_NOW_BIN") |> result.unwrap("teal-now")
}

fn temp_dir() -> String {
  envoy.get("TMPDIR")
  |> result.unwrap("/tmp")
  |> string.replace("//", "/")
  |> trim_slash
}

fn trim_slash(path: String) -> String {
  case string.ends_with(path, "/") {
    True -> string.drop_end(path, 1)
    False -> path
  }
}

@external(erlang, "erlang", "unique_integer")
fn unique() -> Int
