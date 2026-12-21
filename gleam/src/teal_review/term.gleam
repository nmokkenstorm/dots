//// Local clock reads and thumbnail fetch FFI for teal_review; raw TUI delegates to dots/tui.

import dots/tui.{type Size}
import gleam/option.{type Option}
import teal_review/time.{type LocalTime, LocalTime}

pub fn with_raw(callback: fn() -> Nil) -> Nil {
  tui.with_raw(callback)
}

pub fn next_key(timeout_ms: Int) -> String {
  tui.next_key(timeout_ms)
}

pub fn write(text: String) -> Nil {
  tui.write(text)
}

pub fn size() -> Size {
  tui.size()
}

@external(erlang, "teal_review_ffi", "local_stamp")
fn raw_local_stamp(
  stamp: String,
) -> Result(#(Int, Int, Int, Int, Int, Int, Int), Nil)

pub fn local_stamp(stamp: String) -> Option(LocalTime) {
  case raw_local_stamp(stamp) {
    Ok(#(epoch, year, month, day, hour, minute, weekday)) ->
      option.Some(LocalTime(epoch, year, month, day, hour, minute, weekday))
    Error(Nil) -> option.None
  }
}

@external(erlang, "teal_review_ffi", "now_local")
fn raw_now_local() -> #(Int, Int, Int, Int, Int, Int, Int)

pub fn now_local() -> LocalTime {
  let #(epoch, year, month, day, hour, minute, weekday) = raw_now_local()
  LocalTime(epoch, year, month, day, hour, minute, weekday)
}

@external(erlang, "teal_review_ffi", "fetch_thumb")
pub fn fetch_thumb(
  cache_key: String,
  video_id: String,
  query: String,
  cache_dir: String,
  cols: Int,
  rows: Int,
  want_png: Bool,
) -> Nil

@external(erlang, "teal_review_ffi", "fetch_thumb_sync")
pub fn fetch_thumb_sync(
  cache_key: String,
  video_id: String,
  query: String,
  cache_dir: String,
  cols: Int,
  rows: Int,
) -> Result(String, Nil)
