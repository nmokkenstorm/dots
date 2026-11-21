//// The teal-now review pane: keyboard-driven decisions on held plays, every change made by `teal-now review`.

import envoy
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import simplifile
import teal_review/row.{type Row}
import teal_review/term
import teal_review/view.{
  type Command, type Item, type Style, Approve, Open, Quit, Reject,
}

const refresh_ms = 2000

pub fn main() -> Nil {
  term.start()
  loop(0, "")
  term.stop()
}

fn loop(cursor: Int, message: String) -> Nil {
  let all = view.items(read_queue())
  let cursor = view.clamp(cursor, list.length(all))
  draw(all, cursor, message)
  let #(cursor, command) =
    view.on_key(
      cursor,
      view.key_of(term.next_key(refresh_ms)),
      list.length(all),
    )
  case command, selected(all, cursor) {
    Some(Quit), _ -> Nil
    Some(command), Some(item) -> loop(cursor, carry_out(command, item))
    _, _ -> loop(cursor, message)
  }
}

fn selected(all: List(Item), cursor: Int) -> Option(Item) {
  list.drop(all, cursor) |> list.first |> option.from_result
}

fn carry_out(command: Command, item: Item) -> String {
  case command {
    Approve(remember) -> decide(view.targets(item), "approve", remember)
    Reject(remember) -> decide(view.targets(item), "reject", remember)
    Open ->
      case view.url_of(item) {
        Some(url) ->
          teal_now(["review", "open", url])
          |> result.replace("opened " <> url)
          |> either
        None -> "nothing to open for this play"
      }
    Quit -> ""
  }
}

/// The rows travel as their original lines, so teal-now removes exactly these even if the daemon appended since.
fn decide(rows: List(Row), verb: String, remember: Bool) -> String {
  let file =
    temp_dir()
    <> "/teal-review-"
    <> int.to_string(int.absolute_value(unique()))
    <> ".json"
  let payload =
    "[" <> string.join(list.map(rows, fn(row) { row.line }), ",") <> "]"
  let flag = case remember {
    True -> " --remember"
    False -> ""
  }
  let outcome = case simplifile.write(file, payload) {
    Error(error) ->
      Error("could not stage the rows: " <> simplifile.describe_error(error))
    Ok(Nil) ->
      run_shell(
        teal_now_bin()
        <> " review decide "
        <> verb
        <> flag
        <> " < "
        <> quote(file),
      )
  }
  let _ = simplifile.delete(file)
  either(outcome)
}

fn either(outcome: Result(String, String)) -> String {
  case outcome {
    Ok(text) | Error(text) -> text
  }
}

fn teal_now(args: List(String)) -> Result(String, String) {
  case term.run(teal_now_bin(), args) {
    #(0, output) -> Ok(string.trim(output))
    #(_, output) -> Error("teal-now: " <> string.trim(output))
  }
}

fn run_shell(script: String) -> Result(String, String) {
  case term.run("sh", ["-c", script]) {
    #(0, output) -> Ok(string.trim(output))
    #(_, output) -> Error("teal-now: " <> string.trim(output))
  }
}

fn quote(path: String) -> String {
  "'" <> string.replace(path, "'", "'\\''") <> "'"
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

fn read_queue() -> List(Row) {
  let home = envoy.get("HOME") |> result.unwrap("")
  let state =
    envoy.get("TEAL_NOW_STATE")
    |> result.unwrap(home <> "/.local/state/teal-now")
  simplifile.read(state <> "/review.jsonl")
  |> result.unwrap("")
  |> row.parse_queue
}

fn draw(all: List(Item), cursor: Int, message: String) -> Nil {
  let size = term.size()
  let frame =
    list.append(view.lines(all, cursor, term.local_clock), [
      #(message, view.Dim),
    ])
    |> list.take(size.rows - 1)
    |> list.map(fn(line) {
      styled(string.slice(line.0, 0, size.columns - 1), line.1)
    })
    |> string.join("\r\n")
  term.write("\u{1b}[H\u{1b}[2J" <> frame)
}

fn styled(text: String, style: Style) -> String {
  let code = case style {
    view.Title | view.Header -> "1"
    view.Dim -> "2"
    view.Selected -> "7"
    view.Plain -> "0"
  }
  "\u{1b}[" <> code <> "m" <> text <> "\u{1b}[0m"
}
