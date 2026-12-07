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
import panebar/sys
import simplifile

const interval_ms = 2500

const list_format = "#{pane_id}\t#{pane_current_path}\t#{pane_current_command}\t#{@pb_color}\t#{@pb_text}\t#{@pb_prefix}\t#{@pb_git}\t#{@pb_dir}\t#{@pb_cmd}"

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
    Ok(_lock) -> loop()
  }
}

pub fn status() -> String {
  case sys.probe_lock(lock_path()) {
    True -> "panebar: running"
    False -> "panebar: off"
  }
}

pub fn tick() -> Nil {
  case sys.run_output("tmux", ["list-panes", "-a", "-F", list_format]) {
    Error(_) -> Nil
    Ok(output) -> {
      let panes = pane.parse_snapshots(output)
      let unique_paths =
        panes
        |> list.map(fn(p) { p.path })
        |> list.unique

      let fallback_color = read_default_color()
      let home = home_dir()

      let computed =
        sys.parallel_map(unique_paths, fn(path) {
          #(path, compute_path_data(path, home, fallback_color))
        })
        |> dict.from_list

      case pane.diff_tmux_args(panes, computed) {
        [] -> Nil
        args -> {
          let _ = sys.run_status("tmux", args)
          Nil
        }
      }
    }
  }
}

fn loop() -> Nil {
  case sys.run_status("tmux", ["has-session"]) {
    0 -> {
      tick()
      process.sleep(interval_ms)
      loop()
    }
    _ -> Nil
  }
}

fn read_default_color() -> String {
  case sys.run_output("tmux", ["show-option", "-gqv", "@panebar_default_color"]) {
    Ok(raw) ->
      case config.validate_color(raw) {
        Some(c) -> c
        None -> config.default_color
      }
    Error(_) -> config.default_color
  }
}

fn compute_path_data(path: String, home: String, fallback_color: String) -> PathData {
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

  PathData(
    color: project.color,
    text: project.text,
    prefix: project.prefix,
    git: git_seg,
    dir: dir,
  )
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
