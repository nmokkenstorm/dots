//// Pure presentation: selectable queue items into styled lines and clipped ANSI frames.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import teal_review/input
import teal_review/queue.{type Item, MixHeader, Play}
import teal_review/row.{type Mix, type Row}
import teal_review/term.{type Size}

pub type Style {
  Title
  Dim
  Header
  Plain
  Selected
}

const footer =
  "a approve  A approve+allow  r reject  R reject+deny  o open  q quit"

/// Render a full screen frame clipped to the terminal size.
pub fn frame(
  all: List(Item),
  cursor: Int,
  message: String,
  size: Size,
  clock: fn(String) -> String,
) -> String {
  let body =
    list.append(lines(all, cursor, clock), [#(message, Dim)])
    |> list.take(int.max(0, size.rows - 1))
    |> list.map(fn(line) {
      styled(string.slice(line.0, 0, int.max(0, size.columns - 1)), line.1)
    })
    |> string.join("\r\n")
  "\u{1b}[H\u{1b}[2J" <> body
}

/// `clock` turns a stored playedTime into local HH:MM; it is the only impure dependency.
pub fn lines(
  all: List(Item),
  cursor: Int,
  clock: fn(String) -> String,
) -> List(#(String, Style)) {
  case all {
    [] -> [
      #("TEAL REVIEW", Title),
      #("", Dim),
      #("nothing held, all clear", Dim),
      #("q or Esc to quit", Dim),
    ]
    _ -> {
      let held = queue.held_count(all)
      let body =
        list.index_map(all, fn(item, index) {
          format_item(item, index == cursor, clock)
        })
      let about = case
        queue.selected(all, input.clamp(cursor, list.length(all)))
      {
        Some(item) -> detail(item)
        None -> ""
      }
      list.flatten([
        [
          #("TEAL REVIEW  " <> int.to_string(held) <> " held", Title),
          #("", Dim),
        ],
        body,
        [#("", Dim), #(about, Dim), #(footer, Dim)],
      ])
    }
  }
}

fn format_item(
  item: Item,
  is_selected: Bool,
  clock: fn(String) -> String,
) -> #(String, Style) {
  let marker = case is_selected {
    True -> "> "
    False -> "  "
  }
  let text = case item {
    Play(row) -> row_line(row, clock)
    MixHeader(mix, rows) -> header_line(mix, list.length(rows))
  }
  let style = case is_selected, item {
    True, _ -> Selected
    False, MixHeader(_, _) -> Header
    False, Play(_) -> Plain
  }
  #(marker <> text, style)
}

fn row_line(row: Row, clock: fn(String) -> String) -> String {
  "[hold] "
  <> clock(row.played_time)
  <> "  "
  <> row.track
  <> "  ·  "
  <> string.join(row.artists, ", ")
}

fn header_line(mix: Mix, count: Int) -> String {
  let title =
    "-- " <> mix.title <> " (mix, " <> int.to_string(count) <> " tracks) "
  title <> string.repeat("-", int.max(0, 62 - string.length(title)))
}

fn detail(item: Item) -> String {
  case item {
    MixHeader(_, rows) ->
      int.to_string(list.length(rows))
      <> " held from this mix; a/r act on all of them"
    Play(row) -> {
      let length = case row.duration {
        Some(seconds) ->
          int.to_string(seconds / 60)
          <> ":"
          <> string.pad_start(int.to_string(seconds % 60), 2, "0")
        None -> "length unknown"
      }
      let client =
        string.split(row.agent, " ")
        |> list.first
        |> result.unwrap("")
      row.reason <> " · " <> length <> " · " <> client
    }
  }
}

fn styled(text: String, style: Style) -> String {
  let code = case style {
    Title | Header -> "1"
    Dim -> "2"
    Selected -> "7"
    Plain -> "0"
  }
  "\u{1b}[" <> code <> "m" <> text <> "\u{1b}[0m"
}
