//// Collaborative window tab naming: combines each pane's project, SSH host, or command
//// into a concise tab name, while respecting manual user renames.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/string

const max_tab_len = 26

pub type WindowPane {
  WindowPane(
    window_id: String,
    window_name: String,
    auto_rename: Bool,
    pb_auto_name: String,
    project_label: String,
    pane_title: String,
    host: String,
    command: String,
  )
}

/// Derive a single pane's vote for the window tab name.
/// Priority: SSH host from pane_title -> project/repo label -> normalized command.
pub fn pane_vote(pane: WindowPane) -> String {
  case ssh_host_from_title(pane.pane_title, pane.host) {
    "" ->
      case string.trim(pane.project_label) {
        "" -> string.trim(pane.command)
        label -> label
      }
    ssh_host -> ssh_host
  }
}

/// Extract a remote host label when pane_title indicates an SSH session
/// (e.g. `ssh asahi` or `asahi: spotify-teal · python3`).
pub fn ssh_host_from_title(title: String, local_host: String) -> String {
  let t = string.trim(title)
  case t == "" || t == local_host {
    True -> ""
    False ->
      case t {
        "ssh " <> rest ->
          rest
          |> string.trim
          |> string.split(" ")
          |> list.first
          |> unwrap_str
        _ ->
          case string.split_once(t, ":") {
            Ok(#(prefix, _)) -> {
              let p = string.trim(prefix)
              // Ignore agent prefixes like `agy: ...` or `claude: ...`
              case is_agent_prefix(p) || string.contains(p, " ") || p == "" {
                True -> ""
                False -> p
              }
            }
            Error(_) -> ""
          }
      }
  }
}

fn is_agent_prefix(prefix: String) -> Bool {
  case string.lowercase(prefix) {
    "agy" | "claude" | "codex" | "gemini" -> True
    _ -> False
  }
}

/// Combine votes from all panes in a window into a compact tab name.
pub fn collaborate(votes: List(String)) -> String {
  let unique =
    votes
    |> list.map(string.trim)
    |> list.filter(fn(v) { v != "" })
    |> dedupe_preserve_order([])

  case unique {
    [] -> ""
    [only] -> truncate(only, max_tab_len)
    [a, b] -> truncate(a <> "+" <> b, max_tab_len)
    [a, b, ..rest] -> {
      let extra = "+" <> int.to_string(list.length(rest))
      truncate(a <> "+" <> b, max_tab_len - string.length(extra)) <> extra
    }
  }
}

/// Compute tmux commands to rename windows whose names are still managed by panebar.
/// A window is managed if `automatic-rename` is on OR its current name still matches
/// `@pb_auto_name` (meaning the user has not manually renamed it).
pub fn diff_window_args(panes: List(WindowPane)) -> List(String) {
  let by_window: Dict(String, List(WindowPane)) =
    list.fold(panes, dict.new(), fn(acc, p) {
      let existing = case dict.get(acc, p.window_id) {
        Ok(list_) -> list_
        Error(_) -> []
      }
      dict.insert(acc, p.window_id, list.append(existing, [p]))
    })

  let window_ids =
    panes
    |> list.map(fn(p) { p.window_id })
    |> dedupe_preserve_order([])

  let commands =
    list.flat_map(window_ids, fn(win_id) {
      case dict.get(by_window, win_id) {
        Error(_) -> []
        Ok([]) -> []
        Ok([first, ..] as group) -> {
          let managed =
            first.auto_rename
            || {
              first.pb_auto_name != ""
              && first.window_name == first.pb_auto_name
            }
          case managed {
            False -> []
            True -> {
              let desired =
                group
                |> list.map(pane_vote)
                |> collaborate
              case desired == "" || desired == first.window_name {
                True ->
                  case first.pb_auto_name == desired || desired == "" {
                    True -> []
                    False -> [
                      [
                        "set-option",
                        "-wq",
                        "-t",
                        win_id,
                        "@pb_auto_name",
                        desired,
                      ],
                    ]
                  }
                False -> [
                  ["rename-window", "-t", win_id, desired],
                  ["set-option", "-wq", "-t", win_id, "@pb_auto_name", desired],
                ]
              }
            }
          }
        }
      }
    })

  commands
  |> list.intersperse([";"])
  |> list.flatten
}

fn truncate(s: String, limit: Int) -> String {
  case string.length(s) <= limit || limit <= 1 {
    True -> s
    False -> string.slice(s, 0, limit - 1) <> "…"
  }
}

fn unwrap_str(res: Result(String, a)) -> String {
  case res {
    Ok(s) -> s
    Error(_) -> ""
  }
}

fn dedupe_preserve_order(
  items: List(String),
  seen: List(String),
) -> List(String) {
  case items {
    [] -> []
    [first, ..rest] ->
      case list.contains(seen, first) {
        True -> dedupe_preserve_order(rest, seen)
        False -> [first, ..dedupe_preserve_order(rest, [first, ..seen])]
      }
  }
}
