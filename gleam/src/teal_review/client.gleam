//// IO boundary for teal-now: reading review.jsonl, caching thumbnails, and running review subcommands.

import dots/ansi.{type ColorMode}
import dots/proc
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
import teal_review/term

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
      case proc.run("tmux", ["show", "-gv", "allow-passthrough"]) {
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
      thumb_source(selected) |> option.then(load_cached_or_fetch(_, mode))
  }
}

pub fn attach_origin(row: Row, url: String) -> Bool {
  case with_stdin_json(row.line, ["review", "attach-origin", url]) {
    Ok("enriched") -> True
    _ -> False
  }
}

pub fn carry_out(command: Command, item: Item) -> String {
  case command {
    Decide(decision) -> {
      let rows = queue.targets(item)
      let payload =
        "[" <> string.join(list.map(rows, fn(r) { r.line }), ",") <> "]"
      with_stdin_json(payload, decision_args(decision)) |> unwrap_message
    }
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
  let #(key, video_id, query) = case source {
    VideoId(id) -> #(id, id, "")
    Search(k, q) -> #(k, "", q)
  }
  case mode {
    NoArt -> None
    Kitty(in_tmux) ->
      case simplifile.read_bits(dir <> "/" <> key <> ".png") {
        Ok(bytes) ->
          Some(KittyArt(bit_array.base64_encode(bytes, True), in_tmux))
        Error(_) -> {
          term.fetch_thumb(
            key,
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
      case simplifile.read_bits(dir <> "/" <> key <> ".rgb") {
        Ok(bytes) ->
          art.half_blocks(bytes, art.thumb_cols, art.thumb_rows)
          |> option.map(HalfBlockArt)
        Error(_) -> {
          term.fetch_thumb(
            key,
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

fn open_item(item: Item) -> String {
  case queue.url_of(item) {
    Some(url) ->
      teal_now(["review", "open", url])
      |> result.replace("opened " <> url)
      |> unwrap_message
    None -> "nothing to open for this play"
  }
}

/// Stage JSON to a PID-scoped temp file and pass via argv so shell quoting cannot break.
fn with_stdin_json(
  payload: String,
  args: List(String),
) -> Result(String, String) {
  let file =
    temp_dir()
    <> "/teal-review-"
    <> proc.pid()
    <> "-"
    <> int.to_string(int.absolute_value(unique()))
    <> ".json"
  let outcome = case simplifile.write(file, payload) {
    Error(error) ->
      Error("could not stage payload: " <> simplifile.describe_error(error))
    Ok(Nil) -> {
      let sh_args = [
        "-c",
        "file=\"$1\"; bin=\"$2\"; shift 2; exec \"$bin\" \"$@\" < \"$file\"",
        "_",
        file,
        teal_now_bin(),
        ..args
      ]
      run_checked("sh", sh_args)
    }
  }
  let _ = simplifile.delete(file)
  outcome
}

fn teal_now(args: List(String)) -> Result(String, String) {
  run_checked(teal_now_bin(), args)
}

fn run_checked(bin: String, args: List(String)) -> Result(String, String) {
  case proc.run(bin, args) {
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
  let raw =
    envoy.get("TMPDIR") |> result.unwrap("/tmp") |> string.replace("//", "/")
  case string.ends_with(raw, "/") {
    True -> string.drop_end(raw, 1)
    False -> raw
  }
}

@external(erlang, "erlang", "unique_integer")
fn unique() -> Int
