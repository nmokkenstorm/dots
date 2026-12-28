//// The pane-border daemon: polls tmux panes concurrently on BEAM and pushes only diffs.

import envoy
import gleam/dict
import gleam/erlang/process
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import panebar/config
import panebar/git
import panebar/pane.{type PathData, PathData}
import panebar/reeds_reaper
import panebar/sys
import panebar/window.{WindowPane}
import simplifile

const interval_ms = 2500

const list_format =
  "#{pane_id}\t#{window_id}\t#{window_name}\t#{automatic-rename}\t#{@pb_auto_name}\t#{pane_title}\t#{host}\t#{pane_current_path}\t#{pane_current_command}\t#{@pb_color}\t#{@pb_text}\t#{@pb_prefix}\t#{@pb_git}\t#{@pb_dir}\t#{@pb_cmd}\t#{@pb_pr}\t#{@pb_usage}\t#{@reeds_name}\t#{@reeds_auto_name}\t#{@reeds_task_topic}"

pub fn state_dir() -> String {
  let base = case envoy.get("XDG_STATE_HOME") {
    Ok(dir) if dir != "" -> dir
    _ -> home_dir() <> "/.local/state"
  }
  base <> "/panebar"
}

pub fn lock_path() -> String {
  state_dir() <> "/daemon.sock"
}

pub fn run() -> Nil {
  let _ = simplifile.create_directory_all(state_dir())
  case sys.hold_lock(lock_path()) {
    Error("already running") -> Nil
    Error(reason) ->
      io.println_error("panebar: cannot take the daemon lock: " <> reason)
    Ok(_lock) -> loop(dict.new())
  }
}

pub fn status() -> String {
  case sys.probe_lock(lock_path()) {
    True -> "panebar: running"
    False -> "panebar: off"
  }
}

pub fn tick() -> Nil {
  let _ = tick_with(dict.new())
  Nil
}

fn tick_with(
  tracked_reeds: dict.Dict(String, String),
) -> dict.Dict(String, String) {
  case sys.run_output("tmux", ["list-panes", "-a", "-F", list_format]) {
    Error(_) -> tracked_reeds
    Ok(output) -> {
      let panes = pane.parse_snapshots(output)
      let reeds_panes = reeds_reaper.parse_reeds_panes(output)
      let reap = reeds_reaper.plan_reap(tracked_reeds, reeds_panes)
      let unique_paths =
        panes
        |> list.map(fn(p) { p.path })
        |> list.unique

      let fallback_color = read_default_color()
      let home = home_dir()
      let pr_by_space = read_pr_by_space(unique_paths, home)

      let computed =
        sys.parallel_map(unique_paths, fn(path) {
          #(path, compute_path_data(path, home, fallback_color, pr_by_space))
        })
        |> dict.from_list

      let pane_args = pane.diff_tmux_args(panes, computed)
      let window_panes =
        list.map(panes, fn(p) {
          let label = case dict.get(computed, p.path) {
            Ok(data) -> data.project_label
            Error(_) -> ""
          }
          WindowPane(
            window_id: p.window_id,
            window_name: p.window_name,
            auto_rename: p.auto_rename,
            pb_auto_name: p.pb_auto_name,
            project_label: label,
            pane_title: p.pane_title,
            host: p.host,
            command: pane.normalize_command(p.command),
          )
        })
      let win_args = window.diff_window_args(window_panes)

      let all_args =
        [pane_args, win_args, reap.tmux_args]
        |> list.filter(fn(group) { group != [] })
        |> list.intersperse([";"])
        |> list.flatten

      case all_args {
        [] -> Nil
        args -> {
          let _ = sys.run_status("tmux", args)
          Nil
        }
      }
      reeds_reaper.publish_done_topics(reap.done_topics)
      reap.next_tracked
    }
  }
}

fn loop(tracked_reeds: dict.Dict(String, String)) -> Nil {
  case sys.run_status("tmux", ["has-session"]) {
    0 -> {
      let next_tracked = tick_with(tracked_reeds)
      process.sleep(interval_ms)
      loop(next_tracked)
    }
    _ -> Nil
  }
}

fn read_default_color() -> String {
  case
    sys.run_output("tmux", ["show-option", "-gqv", "@panebar_default_color"])
  {
    Ok(raw) ->
      case config.validate_color(raw) {
        Some(c) -> c
        None -> config.default_color
      }
    Error(_) -> config.default_color
  }
}

fn read_pr_by_space(
  paths: List(String),
  home: String,
) -> dict.Dict(String, String) {
  let spaces =
    paths
    |> list.map(fn(p) { pane.space_from_path(p, home) })
    |> list.unique

  list.map(spaces, fn(space) {
    let opt = case space {
      "" -> "@bar_pr"
      s -> "@bar_pr_" <> s
    }
    let val = case sys.run_output("tmux", ["show-option", "-gqv", opt]) {
      Ok(raw) -> string.trim(raw)
      Error(_) -> ""
    }
    #(space, val)
  })
  |> dict.from_list
}

fn compute_path_data(
  path: String,
  home: String,
  fallback_color: String,
  pr_by_space: dict.Dict(String, String),
) -> PathData {
  let git_top = git_rev_parse(path, ["--show-toplevel"])
  let git_common_parent = case git_top {
    None -> None
    Some(_) ->
      git_rev_parse(path, ["--path-format=absolute", "--git-common-dir"])
      |> option.then(config.parent_dir)
  }

  let project = resolve_config(path, git_top, git_common_parent, fallback_color)
  let git_seg = case git_top {
    None -> ""
    Some(_) -> read_git_segment(path)
  }
  let dir = pane.shorten_path(path, home)
  let project_label = case project.prefix {
    "" ->
      case git_common_parent, git_top {
        Some(common), _ -> basename(common)
        None, Some(top) -> basename(top)
        None, None -> ""
      }
    prefix -> prefix
  }
  let space = pane.space_from_path(path, home)
  let pr = case dict.get(pr_by_space, space) {
    Ok(v) -> v
    Error(_) -> ""
  }

  PathData(
    color: project.color,
    text: project.text,
    prefix: project.prefix,
    git: git_seg,
    dir: dir,
    project_label: project_label,
    pr: pr,
  )
}

fn basename(path: String) -> String {
  path
  |> string.split("/")
  |> list.filter(fn(s) { s != "" })
  |> list.last
  |> fn(r) {
    case r {
      Ok(name) -> name
      Error(_) -> ""
    }
  }
}

fn git_rev_parse(path: String, extra: List(String)) -> Option(String) {
  case sys.run_output("git", list.flatten([["-C", path, "rev-parse"], extra])) {
    Ok(out) ->
      case string.trim(out) {
        "" -> None
        trimmed -> Some(trimmed)
      }
    Error(_) -> None
  }
}

fn read_git_segment(path: String) -> String {
  case
    sys.run_output("git", [
      "-C",
      path,
      "--no-optional-locks",
      "status",
      "--porcelain=v2",
      "--branch",
    ])
  {
    Ok(out) -> out |> git.parse_porcelain_v2 |> git.format
    Error(_) -> ""
  }
}

fn resolve_config(
  path: String,
  git_top: Option(String),
  git_common_parent: Option(String),
  fallback_color: String,
) -> config.ProjectConfig {
  let dirs = config.search_dirs(path, git_top, git_common_parent)
  case find_conf_content(dirs) {
    Some(content) -> config.parse_conf(content, fallback_color)
    None -> config.defaults(fallback_color)
  }
}

fn find_conf_content(dirs: List(String)) -> Option(String) {
  case dirs {
    [] -> None
    [dir, ..rest] ->
      case read_first_existing([dir <> "/.panebar.conf", dir <> "/.nut.conf"]) {
        Some(content) -> Some(content)
        None -> find_conf_content(rest)
      }
  }
}

fn read_first_existing(paths: List(String)) -> Option(String) {
  case paths {
    [] -> None
    [file, ..rest] ->
      case simplifile.read(file) {
        Ok(content) -> Some(content)
        Error(_) -> read_first_existing(rest)
      }
  }
}

fn home_dir() -> String {
  case envoy.get("HOME") {
    Ok(h) -> h
    Error(_) -> ""
  }
}
