//// Pane metadata parsing, command normalization, path shortening, and minimal tmux diffing.

import gleam/dict.{type Dict}
import gleam/list
import gleam/string
import panebar/config

pub type PaneSnapshot {
  PaneSnapshot(
    id: String,
    window_id: String,
    window_name: String,
    auto_rename: Bool,
    pb_auto_name: String,
    pane_title: String,
    host: String,
    path: String,
    command: String,
    color: String,
    text: String,
    prefix: String,
    git: String,
    dir: String,
    cmd: String,
    pr: String,
    usage: String,
  )
}

pub type PathData {
  PathData(
    color: String,
    text: String,
    prefix: String,
    git: String,
    dir: String,
    project_label: String,
    pr: String,
  )
}

/// Extract a normalized workspace space name (e.g. `acme`, `mokkenstorm_dev`,
/// `personal`) from `<home>/Developer/<space>/...`, or "" if outside Developer.
pub fn space_from_path(path: String, home: String) -> String {
  let dev_prefix = home <> "/Developer/"
  case home != "" && string.starts_with(path, dev_prefix) {
    False -> ""
    True -> {
      let rest = string.drop_start(path, string.length(dev_prefix))
      case string.split(rest, "/") {
        [space, ..] if space != "" -> string.replace(space, each: "-", with: "_")
        _ -> ""
      }
    }
  }
}

/// Parse tab-separated `tmux list-panes -a -F ...` output.
pub fn parse_snapshots(output: String) -> List(PaneSnapshot) {
  output
  |> string.split("\n")
  |> list.filter_map(parse_snapshot_line)
}

fn parse_snapshot_line(line: String) -> Result(PaneSnapshot, Nil) {
  case string.split(line, "\t") {
    [
      id,
      window_id,
      window_name,
      auto_rename,
      pb_auto_name,
      pane_title,
      host,
      path,
      command,
      color,
      text,
      prefix,
      git,
      dir,
      cmd,
      pr,
      usage,
      ..
    ]
      if id != ""
    ->
      Ok(PaneSnapshot(
        id: id,
        window_id: window_id,
        window_name: window_name,
        auto_rename: auto_rename == "1",
        pb_auto_name: pb_auto_name,
        pane_title: pane_title,
        host: host,
        path: path,
        command: command,
        color: color,
        text: text,
        prefix: prefix,
        git: git,
        dir: dir,
        cmd: cmd,
        pr: pr,
        usage: usage,
      ))
    _ -> Error(Nil)
  }
}

/// Claude Code reports its bare semver (e.g. `2.1.45`) as pane_current_command.
pub fn normalize_command(command: String) -> String {
  let trimmed = string.trim(command)
  case string.starts_with(trimmed, "2.") {
    True -> "claude"
    False -> config.escape_tmux(trimmed)
  }
}

/// Shorten a directory path for compact pane-border display.
/// Replaces $HOME with `~`, and abbreviates intermediate parents when deep.
pub fn shorten_path(path: String, home: String) -> String {
  let replaced = case home != "" && path == home {
    True -> "~"
    False ->
      case home != "" && string.starts_with(path, home <> "/") {
        True -> "~" <> string.drop_start(path, string.length(home))
        False -> path
      }
  }
  let parts = string.split(replaced, "/")
  let shortened = case parts {
    [a, b, c, d, ..rest] -> {
      let tail = [c, d, ..rest]
      let #(middle, last_two) = split_last_two(tail)
      let abbrev = list.map(middle, abbreviate_segment)
      string.join(list.flatten([[a, b], abbrev, last_two]), "/")
    }
    _ -> replaced
  }
  config.escape_tmux(shortened)
}

fn split_last_two(items: List(String)) -> #(List(String), List(String)) {
  case list.reverse(items) {
    [last, prev, ..rest] -> #(list.reverse(rest), [prev, last])
    _ -> #([], items)
  }
}

fn abbreviate_segment(seg: String) -> String {
  case seg {
    "" -> ""
    "." <> rest -> "." <> string.slice(rest, 0, 1)
    _ -> string.slice(seg, 0, 1)
  }
}

/// Build a single batched `tmux` argument list for only the options that changed.
pub fn diff_tmux_args(
  panes: List(PaneSnapshot),
  by_path: Dict(String, PathData),
) -> List(String) {
  let commands =
    list.flat_map(panes, fn(pane) {
      case dict.get(by_path, pane.path) {
        Error(_) -> []
        Ok(data) -> {
          let cmd = normalize_command(pane.command)
          [
            maybe_set(pane.id, "@pb_color", pane.color, data.color),
            maybe_set(pane.id, "@pb_text", pane.text, data.text),
            maybe_set(pane.id, "@pb_prefix", pane.prefix, data.prefix),
            maybe_set(pane.id, "@pb_git", pane.git, data.git),
            maybe_set(pane.id, "@pb_dir", pane.dir, data.dir),
            maybe_set(pane.id, "@pb_cmd", pane.cmd, cmd),
            maybe_set(pane.id, "@pb_pr", pane.pr, data.pr),
            maybe_clear_stale_usage(pane.id, cmd, pane.usage),
          ]
          |> list.filter(fn(args) { args != [] })
        }
      }
    })

  commands
  |> list.intersperse([";"])
  |> list.flatten
}

fn maybe_clear_stale_usage(
  pane_id: String,
  cmd: String,
  current_usage: String,
) -> List(String) {
  case current_usage == "" || is_agent_command(cmd) {
    True -> []
    False -> ["set-option", "-pq", "-t", pane_id, "@pb_usage", ""]
  }
}

pub fn is_agent_command(cmd: String) -> Bool {
  case string.lowercase(cmd) {
    "claude" | "antigravity" | "agy" | "codex" -> True
    _ -> False
  }
}

fn maybe_set(
  pane_id: String,
  option: String,
  current: String,
  desired: String,
) -> List(String) {
  case current == desired {
    True -> []
    False -> ["set-option", "-pq", "-t", pane_id, option, desired]
  }
}
