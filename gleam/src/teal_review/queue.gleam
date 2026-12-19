//// Held rows grouped into selectable mix headers and individual plays.

import gleam/list
import gleam/option.{type Option, None, Some}
import teal_review/row.{type Mix, type Row}

pub type Group {
  Lone(row: Row)
  MixGroup(mix: Mix, rows: List(Row))
}

pub type Item {
  MixHeader(mix: Mix, rows: List(Row))
  Play(row: Row)
}

/// Mix segments gather at their first segment's position; lone plays keep their place.
pub fn groups(rows: List(Row)) -> List(Group) {
  rows
  |> list.fold([], insert_row)
  |> list.reverse
}

fn insert_row(acc: List(Group), row: Row) -> List(Group) {
  case row.group {
    None -> [Lone(row), ..acc]
    Some(mix) ->
      case has_mix(acc, mix.url) {
        False -> [MixGroup(mix, [row]), ..acc]
        True ->
          list.map(acc, fn(group) {
            case group {
              MixGroup(existing, members) if existing.url == mix.url ->
                MixGroup(existing, list.append(members, [row]))
              other -> other
            }
          })
      }
  }
}

fn has_mix(acc: List(Group), url: String) -> Bool {
  list.any(acc, fn(group) {
    case group {
      MixGroup(mix, _) -> mix.url == url
      Lone(_) -> False
    }
  })
}

pub fn items(rows: List(Row)) -> List(Item) {
  groups(rows)
  |> list.flat_map(fn(group) {
    case group {
      Lone(row) -> [Play(row)]
      MixGroup(mix, members) -> [
        MixHeader(mix, members),
        ..list.map(members, Play)
      ]
    }
  })
}

pub fn targets(item: Item) -> List(Row) {
  case item {
    Play(row) -> [row]
    MixHeader(_, rows) -> rows
  }
}

pub fn url_of(item: Item) -> Option(String) {
  case item {
    Play(row) -> row.origin
    MixHeader(mix, _) ->
      case mix.url {
        "" -> None
        url -> Some(url)
      }
  }
}

pub fn selected(all: List(Item), cursor: Int) -> Option(Item) {
  list.drop(all, cursor) |> list.first |> option.from_result
}

pub fn held_count(all: List(Item)) -> Int {
  list.count(all, fn(item) {
    case item {
      Play(_) -> True
      MixHeader(_, _) -> False
    }
  })
}
