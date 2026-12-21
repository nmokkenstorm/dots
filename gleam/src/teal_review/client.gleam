//// IO boundary for teal-review: reading review.jsonl, caching thumbnails, and executing review actions in-process.

import dots/ansi.{type ColorMode}
import dots/env
import dots/tmux
import envoy
import gleam/bit_array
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
import teal_review/store
import teal_review/term

pub fn state_dir() -> String {
  env.state_dir("TEAL_NOW_STATE", "teal-now")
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
  let in_tmux = tmux.in_tmux()
  let passthrough = kitty_capable && tmux.passthrough_enabled()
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

pub fn attach_origin(r: Row, url: String) -> Bool {
  store.attach_origin(state_dir(), r, url)
}

pub fn carry_out(command: Command, item: Item) -> String {
  case command {
    Decide(decision) -> {
      let #(approve, remember) = case decision {
        Approve(rem) -> #(True, rem)
        Reject(rem) -> #(False, rem)
      }
      let plan = store.decide(queue.targets(item), approve, remember)
      store.carry_out(
        state_dir(),
        plan,
        store.publish_via_goat,
        store.remember_artists,
      )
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
        Play(r) -> string.trim(r.track <> " " <> string.join(r.artists, " "))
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
      case store.open_url(url) {
        Ok(msg) | Error(msg) -> msg
      }
    None -> "nothing to open for this play"
  }
}
