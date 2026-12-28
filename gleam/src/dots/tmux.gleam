//// Shared tmux helpers: pane options, passthrough detection, and format escaping.

import dots/proc
import envoy
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub fn in_tmux() -> Bool {
  envoy.get("TMUX") |> result.is_ok
}

pub fn current_pane() -> Option(String) {
  case envoy.get("TMUX_PANE") {
    Ok(pane) if pane != "" -> Some(pane)
    _ -> None
  }
}

pub fn set_pane_option(pane_id: String, name: String, value: String) -> Int {
  proc.run_status_timeout(
    "tmux",
    ["set-option", "-pq", "-t", pane_id, name, value],
    2000,
  )
}

pub fn show_pane_option(pane_id: String, name: String) -> Option(String) {
  case proc.run_output("tmux", ["show-options", "-pqv", "-t", pane_id, name]) {
    Ok(out) ->
      case string.trim(out) {
        "" -> None
        clean -> Some(clean)
      }
    Error(_) -> None
  }
}

pub fn unset_pane_option(pane_id: String, name: String) -> Int {
  proc.run_status_timeout(
    "tmux",
    ["set-option", "-puq", "-t", pane_id, name],
    2000,
  )
}

pub fn passthrough_enabled() -> Bool {
  case in_tmux() {
    False -> False
    True ->
      case proc.run("tmux", ["show", "-gv", "allow-passthrough"]) {
        #(0, out) -> {
          let val = string.trim(out)
          val == "on" || val == "all"
        }
        _ -> False
      }
  }
}

/// Escape '#' so tmux does not treat literal hashes as format directives.
pub fn escape(value: String) -> String {
  string.replace(value, each: "#", with: "##")
}
