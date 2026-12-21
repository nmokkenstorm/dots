//// Shared XDG state directory and temp directory helpers.

import envoy
import gleam/result
import gleam/string

/// Resolve a tool's state dir: explicit env override, then $XDG_STATE_HOME/<subdir>, then ~/.local/state/<subdir>.
pub fn state_dir(override_var: String, subdir: String) -> String {
  case envoy.get(override_var) {
    Ok(override) if override != "" -> override
    _ ->
      case envoy.get("XDG_STATE_HOME") {
        Ok(xdg) if xdg != "" -> xdg <> "/" <> subdir
        _ -> {
          let home = envoy.get("HOME") |> result.unwrap("")
          home <> "/.local/state/" <> subdir
        }
      }
  }
}

/// Normalized temp directory without a trailing slash.
pub fn temp_dir() -> String {
  let raw =
    envoy.get("TMPDIR") |> result.unwrap("/tmp") |> string.replace("//", "/")
  case string.ends_with(raw, "/") {
    True -> string.drop_end(raw, 1)
    False -> raw
  }
}

/// Last path component after trimming trailing slashes.
pub fn base_name(path: String) -> String {
  let trimmed = trim_trailing_slashes(path)
  case trimmed {
    "" -> ""
    _ -> string.split(trimmed, "/") |> list_last_or("")
  }
}

fn trim_trailing_slashes(path: String) -> String {
  case string.ends_with(path, "/") {
    True -> trim_trailing_slashes(string.drop_end(path, 1))
    False -> path
  }
}

fn list_last_or(items: List(String), fallback: String) -> String {
  case items {
    [] -> fallback
    [only] -> only
    [_, ..rest] -> list_last_or(rest, fallback)
  }
}
