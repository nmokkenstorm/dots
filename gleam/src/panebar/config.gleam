//// Per-project pane-border configuration (.panebar.conf / .nut.conf) and color helpers.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

/// Rose Pine Main defaults.
pub const default_color = "#c4a7e7"

pub const dark_text = "#191724"

pub const light_text = "#e0def4"

pub type ProjectConfig {
  ProjectConfig(color: String, text: String, prefix: String)
}

/// Escape '#' so tmux does not treat literal hashes as format directives.
pub fn escape_tmux(value: String) -> String {
  string.replace(value, each: "#", with: "##")
}

/// Parse a simple key=value config file (.panebar.conf or .nut.conf).
pub fn parse_conf(content: String, fallback_color: String) -> ProjectConfig {
  let pairs =
    content
    |> string.split("\n")
    |> list.filter_map(parse_line)

  let raw_color =
    lookup(pairs, "color")
    |> option.then(validate_color)
  let color = option.unwrap(raw_color, fallback_color)

  let raw_text =
    lookup(pairs, "text")
    |> option.then(validate_color)
  let text = option.unwrap(raw_text, contrast_text(color))

  let prefix =
    lookup(pairs, "prefix")
    |> option.unwrap("")
    |> escape_tmux

  ProjectConfig(color: color, text: text, prefix: prefix)
}

/// Default config when no project config file is present.
pub fn defaults(fallback_color: String) -> ProjectConfig {
  let color = case validate_color(fallback_color) {
    Some(valid) -> valid
    None -> default_color
  }
  ProjectConfig(color: color, text: contrast_text(color), prefix: "")
}

/// Validate a tmux-compatible color (#rrggbb, colour0..255, or named color).
pub fn validate_color(raw: String) -> Option(String) {
  let trimmed = string.trim(raw)
  case trimmed {
    "" -> None
    _ ->
      case parse_hex_rgb(trimmed) {
        Some(_) -> Some(string.lowercase(trimmed))
        None ->
          case is_colour_index(trimmed) || is_named_color(trimmed) {
            True -> Some(string.lowercase(trimmed))
            False -> None
          }
      }
  }
}

/// Choose dark or light Rose Pine text for readable contrast on the given background.
pub fn contrast_text(color: String) -> String {
  case parse_hex_rgb(color) {
    Some(#(r, g, b)) -> {
      // Perceived luminance (0..255000 scale, threshold ~145)
      let luma = r * 299 + g * 587 + b * 114
      case luma >= 145_000 {
        True -> dark_text
        False -> light_text
      }
    }
    None ->
      case string.lowercase(color) {
        "white"
        | "yellow"
        | "cyan"
        | "green"
        | "brightwhite"
        | "brightyellow" -> dark_text
        _ -> light_text
      }
  }
}

/// Ordered list of directories to check for a project config file.
/// Walks from `dir` up to `git_top` (if any), then checks the git common dir's parent
/// (for worktrees), then continues walking up to `/`.
pub fn search_dirs(
  dir: String,
  git_top: Option(String),
  git_common_parent: Option(String),
) -> List(String) {
  let raw = case git_top {
    None -> walk_up(dir, "/")
    Some(top) -> {
      let inside = walk_up(dir, top)
      let worktree_main = case git_common_parent {
        Some(parent) if parent != "" -> [parent]
        _ -> []
      }
      let above = case parent_dir(top) {
        Some(parent) -> walk_up(parent, "/")
        None -> []
      }
      list.flatten([inside, worktree_main, above])
    }
  }
  dedupe_preserve_order(raw, [])
}

fn parse_line(line: String) -> Result(#(String, String), Nil) {
  let trimmed = string.trim(line)
  case trimmed == "" || string.starts_with(trimmed, "#") {
    True -> Error(Nil)
    False ->
      case string.split_once(trimmed, on: "=") {
        Ok(#(k, v)) -> Ok(#(string.trim(k), strip_quotes(string.trim(v))))
        Error(Nil) -> Error(Nil)
      }
  }
}

fn strip_quotes(value: String) -> String {
  let len = string.length(value)
  case len >= 2 {
    False -> value
    True -> {
      let quoted_double =
        string.starts_with(value, "\"") && string.ends_with(value, "\"")
      let quoted_single =
        string.starts_with(value, "'") && string.ends_with(value, "'")
      case quoted_double || quoted_single {
        True -> string.slice(value, at_index: 1, length: len - 2)
        False -> value
      }
    }
  }
}

fn lookup(pairs: List(#(String, String)), key: String) -> Option(String) {
  // Last occurrence wins, matching shell/awk overrides.
  list.fold(pairs, None, fn(acc, pair) {
    case pair.0 == key {
      True -> Some(pair.1)
      False -> acc
    }
  })
}

fn parse_hex_rgb(value: String) -> Option(#(Int, Int, Int)) {
  case string.starts_with(value, "#") && string.length(value) == 7 {
    False -> None
    True -> {
      let hex = string.drop_start(value, 1)
      let r = int.base_parse(string.slice(hex, 0, 2), 16)
      let g = int.base_parse(string.slice(hex, 2, 2), 16)
      let b = int.base_parse(string.slice(hex, 4, 2), 16)
      case r, g, b {
        Ok(rv), Ok(gv), Ok(bv) -> Some(#(rv, gv, bv))
        _, _, _ -> None
      }
    }
  }
}

fn is_colour_index(value: String) -> Bool {
  let lower = string.lowercase(value)
  let rest = case string.starts_with(lower, "colour") {
    True -> Ok(string.drop_start(lower, 6))
    False ->
      case string.starts_with(lower, "color") {
        True -> Ok(string.drop_start(lower, 5))
        False -> Error(Nil)
      }
  }
  case rest {
    Ok(num_str) ->
      case int.parse(num_str) {
        Ok(n) -> n >= 0 && n <= 255
        Error(_) -> False
      }
    Error(_) -> False
  }
}

fn is_named_color(value: String) -> Bool {
  case string.lowercase(value) {
    "black"
    | "red"
    | "green"
    | "yellow"
    | "blue"
    | "magenta"
    | "cyan"
    | "white"
    | "brightblack"
    | "brightred"
    | "brightgreen"
    | "brightyellow"
    | "brightblue"
    | "brightmagenta"
    | "brightcyan"
    | "brightwhite"
    | "default" -> True
    _ -> False
  }
}

fn walk_up(dir: String, stop_at: String) -> List(String) {
  do_walk_up(normalize_dir(dir), normalize_dir(stop_at), [])
  |> list.reverse
}

fn do_walk_up(
  current: String,
  stop_at: String,
  acc: List(String),
) -> List(String) {
  let next_acc = [current, ..acc]
  case current == stop_at || current == "/" || current == "" {
    True -> next_acc
    False ->
      case parent_dir(current) {
        Some(parent) -> do_walk_up(parent, stop_at, next_acc)
        None -> next_acc
      }
  }
}

fn normalize_dir(path: String) -> String {
  case path == "/" {
    True -> "/"
    False ->
      case string.ends_with(path, "/") {
        True -> normalize_dir(string.drop_end(path, 1))
        False -> path
      }
  }
}

pub fn parent_dir(path: String) -> Option(String) {
  let clean = normalize_dir(path)
  case clean == "/" || clean == "" {
    True -> None
    False -> {
      let parts = string.split(clean, "/")
      case list.reverse(parts) {
        [_, ..rest] ->
          case list.reverse(rest) {
            [""] -> Some("/")
            [] -> None
            parent_parts -> Some(string.join(parent_parts, "/"))
          }
        [] -> None
      }
    }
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
