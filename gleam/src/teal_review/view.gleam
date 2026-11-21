//// The pane as pure functions: the held rows grouped into selectable items, keys into commands, items into lines.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import teal_review/row.{type Row}

pub type Group {
  /// A mix's held segments, or a lone play when title is None.
  Group(title: Option(String), url: Option(String), rows: List(Row))
}

pub type Item {
  /// A group's header when row is None.
  Item(group: Group, row: Option(Row))
}

pub type Key {
  Press(String)
  Up
  Down
  Escape
  Other
}

pub type Command {
  Approve(remember: Bool)
  Reject(remember: Bool)
  Open
  Quit
}

pub type Style {
  Title
  Dim
  Header
  Plain
  Selected
}

const footer =
  "a approve  A approve+allow  r reject  R reject+deny  o open  q quit"

/// Mix segments gather at their first segment's position; everything else keeps its own place.
pub fn groups(rows: List(Row)) -> List(Group) {
  rows
  |> list.fold([], fn(acc: List(Group), row: Row) {
    case row.group {
      None -> [Group(None, None, [row]), ..acc]
      Some(mix) ->
        case list.any(acc, fn(group) { group.url == Some(mix.url) }) {
          False -> [Group(Some(mix.title), Some(mix.url), [row]), ..acc]
          True ->
            list.map(acc, fn(group) {
              case group.url == Some(mix.url) {
                True -> Group(..group, rows: list.append(group.rows, [row]))
                False -> group
              }
            })
        }
    }
  })
  |> list.reverse
}

pub fn items(rows: List(Row)) -> List(Item) {
  groups(rows)
  |> list.flat_map(fn(group) {
    let members = list.map(group.rows, fn(row) { Item(group, Some(row)) })
    case group.title {
      Some(_) -> [Item(group, None), ..members]
      None -> members
    }
  })
}

pub fn targets(item: Item) -> List(Row) {
  case item.row {
    Some(row) -> [row]
    None -> item.group.rows
  }
}

pub fn url_of(item: Item) -> Option(String) {
  case item.row {
    Some(row) -> row.origin
    None -> item.group.url
  }
}

/// The token the terminal layer reads ("up", "down", "esc", one character, or "" for nothing) as a key.
pub fn key_of(token: String) -> Key {
  case token {
    "up" -> Up
    "down" -> Down
    "esc" -> Escape
    "" -> Other
    char -> Press(char)
  }
}

pub fn clamp(cursor: Int, count: Int) -> Int {
  int.max(0, int.min(cursor, count - 1))
}

/// Everything a key does: a new cursor and at most one command for the effect layer.
pub fn on_key(cursor: Int, key: Key, count: Int) -> #(Int, Option(Command)) {
  case key {
    Press("j") | Down -> #(clamp(cursor + 1, count), None)
    Press("k") | Up -> #(clamp(cursor - 1, count), None)
    Press("a") -> #(cursor, Some(Approve(False)))
    Press("A") -> #(cursor, Some(Approve(True)))
    Press("r") -> #(cursor, Some(Reject(False)))
    Press("R") -> #(cursor, Some(Reject(True)))
    Press("o") -> #(cursor, Some(Open))
    Press("q") | Escape -> #(cursor, Some(Quit))
    _ -> #(cursor, None)
  }
}

fn row_line(row: Row, clock: fn(String) -> String) -> String {
  "[hold] "
  <> clock(row.played_time)
  <> "  "
  <> row.track
  <> "  ·  "
  <> string.join(row.artists, ", ")
}

fn header_line(group: Group) -> String {
  let title =
    "-- "
    <> option.unwrap(group.title, "")
    <> " (mix, "
    <> int.to_string(list.length(group.rows))
    <> " tracks) "
  title <> string.repeat("-", int.max(0, 62 - string.length(title)))
}

fn detail(item: Item) -> String {
  case item.row {
    None ->
      int.to_string(list.length(item.group.rows))
      <> " held from this mix; a/r act on all of them"
    Some(row) -> {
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
        |> option.from_result
        |> option.unwrap("")
      row.reason <> " · " <> length <> " · " <> client
    }
  }
}

/// `clock` turns a stored playedTime into local HH:MM; it is the only impure thing a frame needs.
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
      let held = list.count(all, fn(item) { option.is_some(item.row) })
      let body =
        list.index_map(all, fn(item, index) {
          let marker = case index == cursor {
            True -> "> "
            False -> "  "
          }
          let text = case item.row {
            Some(row) -> row_line(row, clock)
            None -> header_line(item.group)
          }
          let style = case index == cursor, item.row {
            True, _ -> Selected
            False, None -> Header
            False, Some(_) -> Plain
          }
          #(marker <> text, style)
        })
      let selected =
        list.drop(all, clamp(cursor, list.length(all))) |> list.first
      let about = case selected {
        Ok(item) -> detail(item)
        Error(Nil) -> ""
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
