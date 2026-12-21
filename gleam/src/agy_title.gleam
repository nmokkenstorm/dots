//// agy-title: native Antigravity CLI title command, forwarding usage/quota in-process.

import dots/env
import dots/proc
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/string
import usage_report.{Agy}

const max_len = 38

pub type Payload {
  Payload(
    conversation_title: String,
    agent_state: String,
    project_dir: String,
    current_dir: String,
    cwd: String,
  )
}

pub fn main() -> Nil {
  let raw = string.trim(proc.read_stdin())
  case raw {
    "" -> Nil
    _ ->
      case parse_payload(raw) {
        Error(Nil) -> Nil
        Ok(payload) -> {
          usage_report.record(Agy, raw)
          proc.write_stdout(format_title(payload) <> "\n")
        }
      }
  }
}

pub fn parse_payload(raw: String) -> Result(Payload, Nil) {
  let decoder = {
    use title <- decode.optional_field("conversation_title", "", decode.string)
    use state <- decode.optional_field("agent_state", "idle", decode.string)
    use project_dir <- decode.then(decode.optionally_at(
      ["workspace", "project_dir"],
      "",
      decode.string,
    ))
    use current_dir <- decode.then(decode.optionally_at(
      ["workspace", "current_dir"],
      "",
      decode.string,
    ))
    use cwd <- decode.optional_field("cwd", "", decode.string)
    decode.success(Payload(title, state, project_dir, current_dir, cwd))
  }
  case json.parse(raw, decoder) {
    Ok(p) -> Ok(p)
    Error(_) -> Error(Nil)
  }
}

pub fn state_icon(state: String) -> String {
  case state {
    "working" | "tool_use" | "initializing" | "authenticating" -> "●"
    "reviewing" -> "?"
    "error" -> "!"
    _ -> "✓"
  }
}

pub fn format_title(payload: Payload) -> String {
  let icon = state_icon(payload.agent_state)
  let label = clean_label(payload)
  case label {
    "" -> "agy " <> icon
    _ -> "agy " <> icon <> " " <> label
  }
}

fn clean_label(payload: Payload) -> String {
  let title = collapse_spaces(payload.conversation_title)
  let base = case title {
    "" -> {
      let dir = case payload.project_dir, payload.current_dir {
        p, _ if p != "" -> p
        _, c if c != "" -> c
        _, _ -> payload.cwd
      }
      env.base_name(dir)
    }
    t -> t
  }
  truncate_ellipsis(base, max_len)
}

pub fn collapse_spaces(text: String) -> String {
  text
  |> string.replace("\n", " ")
  |> string.replace("\r", " ")
  |> string.replace("\t", " ")
  |> string.split(" ")
  |> list.filter(fn(part) { part != "" })
  |> string.join(" ")
}

pub fn truncate_ellipsis(text: String, limit: Int) -> String {
  case string.length(text) <= limit {
    True -> text
    False ->
      string.slice(text, 0, limit - 1)
      |> string.trim_end
      <> "…"
  }
}
