//// IO boundary for teal-now: reading review.jsonl and running review subcommands.

import envoy
import gleam/bit_array
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import simplifile
import teal_review/art.{
  type Art, type ImageMode, type ThumbSource, HalfBlock, HalfBlockArt, Kitty,
  KittyArt, NoArt, Search, VideoId,
}
import teal_review/input.{
  type Command, type Decision, Approve, Decide, Open, Quit, Reject,
}
import teal_review/queue.{type Item, MixHeader, Play}
import teal_review/row.{type Row}
import teal_review/term.{type ColorMode}

pub fn state_dir() -> String {
  let home = envoy.get("HOME") |> result.unwrap("")
  envoy.get("TEAL_NOW_STATE")
  |> result.unwrap(home <> "/.local/state/teal-now")
}

pub fn read_queue() -> List(Row) {
  simplifile.read(state_dir() <> "/review.jsonl")
  |> result.unwrap("")
  |> row.parse_queue
}

pub fn image_mode(color_mode: ColorMode) -> ImageMode {
  let term_program =
    envoy.get("TERM_PROGRAM") |> result.unwrap("") |> string.lowercase
  let kitty_capable =
    envoy.get("KITTY_WINDOW_ID") |> result.is_ok
    || envoy.get("GHOSTTY_RESOURCES_DIR") |> result.is_ok
    || term_program == "kitty"
    || term_program == "ghostty"
    || term_program == "wezterm"
  let in_tmux = envoy.get("TMUX") |> result.is_ok
  let passthrough = case in_tmux && kitty_capable {
    False -> False
    True ->
      case term.run("tmux", ["show", "-gv", "allow-passthrough"]) {
        #(0, out) -> {
          let val = string.trim(out)
          val == "on" || val == "all"
        }
        _ -> False
      }
  }
  art.detect_mode(color_mode, kitty_capable, in_tmux, passthrough)
}

/// Load cached thumbnail art for the selected item, or kick off a background fetch.
pub fn load_art(item: Option(Item), mode: ImageMode) -> Option(Art) {
  case mode, item {
    NoArt, _ | _, None -> None
    _, Some(selected) ->
      case thumb_source(selected) {
        None -> None
        Some(source) -> load_cached_or_fetch(source, mode)
      }
  }
}

fn thumb_source(item: Item) -> Option(ThumbSource) {
  case queue.url_of(item) |> option.then(art.youtube_id) {
    Some(id) -> Some(VideoId(id))
    None -> {
      let query = case item {
        Play(row) ->
          string.trim(row.track <> " " <> string.join(row.artists, " "))
        MixHeader(mix, _) -> string.trim(mix.title)
      }
      case query {
        "" -> None
        q -> Some(Search(art.query_key(q), q))
      }
    }
  }
}

fn load_cached_or_fetch(source: ThumbSource, mode: ImageMode) -> Option(Art) {
  let dir = state_dir() <> "/thumbs"
  let #(cache_key, video_id, query) = case source {
    VideoId(id) -> #(id, id, "")
    Search(key, q) -> #(key, "", q)
  }
  case mode {
    NoArt -> None
    Kitty(in_tmux) ->
      case simplifile.read_bits(dir <> "/" <> cache_key <> ".png") {
        Ok(bytes) ->
          Some(KittyArt(bit_array.base64_encode(bytes, True), in_tmux))
        Error(_) -> {
          term.fetch_thumb(
            cache_key,
            video_id,
            query,
            dir,
            art.thumb_cols,
            art.thumb_rows,
            True,
          )
          None
        }
      }
    HalfBlock ->
      case simplifile.read_bits(dir <> "/" <> cache_key <> ".rgb") {
        Ok(bytes) ->
          art.half_blocks(bytes, art.thumb_cols, art.thumb_rows)
          |> option.map(HalfBlockArt)
        Error(_) -> {
          term.fetch_thumb(
            cache_key,
            video_id,
            query,
            dir,
            art.thumb_cols,
            art.thumb_rows,
            False,
          )
          None
        }
      }
  }
}

pub fn attach_origin(row: Row, url: String) -> Bool {
  let file =
    temp_dir()
    <> "/teal-review-origin-"
    <> term.pid()
    <> "-"
    <> int.to_string(int.absolute_value(unique()))
    <> ".json"
  let outcome = case simplifile.write(file, row.line) {
    Error(_) -> Error("")
    Ok(Nil) ->
      run_with_stdin(teal_now_bin(), ["review", "attach-origin", url], file)
  }
  let _ = simplifile.delete(file)
  case outcome {
    Ok("enriched") -> True
    _ -> False
  }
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
    <> term.pid()
    <> "-"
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
