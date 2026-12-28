//// reeds-claude-hooks: idempotently wire reeds pane binding, permission gate, and chat-stop hooks into Claude settings.json.

import argv
import dots/proc
import envoy
import gleam/io
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import simplifile

type HookSpec {
  HookSpec(
    event: String,
    marker: String,
    matcher: Option(String),
    command: String,
    timeout: Int,
  )
}

fn default_specs() -> List(HookSpec) {
  [
    HookSpec(
      event: "SessionStart",
      marker: "reeds-pane-bind",
      matcher: Some(""),
      command: "if command -v reeds-pane-bind >/dev/null 2>&1; then reeds-pane-bind --agent claude; else printf '{}\\n'; fi",
      timeout: 5,
    ),
    HookSpec(
      event: "SessionStart",
      marker: "reeds-task-hook",
      matcher: Some(""),
      command: "if command -v reeds-task-hook >/dev/null 2>&1; then reeds-task-hook --agent claude; else printf '{}\\n'; fi",
      timeout: 5,
    ),
    HookSpec(
      event: "UserPromptSubmit",
      marker: "reeds-task-hook",
      matcher: Some(""),
      command: "if command -v reeds-task-hook >/dev/null 2>&1; then reeds-task-hook --agent claude; else printf '{}\\n'; fi",
      timeout: 5,
    ),
    HookSpec(
      event: "SessionEnd",
      marker: "reeds-task-hook",
      matcher: Some(""),
      command: "if command -v reeds-task-hook >/dev/null 2>&1; then reeds-task-hook --agent claude; else printf '{}\\n'; fi",
      timeout: 5,
    ),
    HookSpec(
      event: "SessionEnd",
      marker: "reeds-pane-bind",
      matcher: Some(""),
      command: "if command -v reeds-pane-bind >/dev/null 2>&1; then reeds-pane-bind --clear; else printf '{}\\n'; fi",
      timeout: 5,
    ),
    HookSpec(
      event: "PermissionRequest",
      marker: "reeds-hook-claude-perm",
      matcher: Some("*"),
      command: "if command -v reeds-hook-claude-perm >/dev/null 2>&1; then reeds-hook-claude-perm; fi",
      timeout: 130,
    ),
    HookSpec(
      event: "Stop",
      marker: "reeds-hook-chat-stop",
      matcher: Some(""),
      command: "if command -v reeds-hook-chat-stop >/dev/null 2>&1; then reeds-hook-chat-stop; else printf '{}\\n'; fi",
      timeout: 10,
    ),
    HookSpec(
      event: "Stop",
      marker: "reeds-task-hook",
      matcher: Some(""),
      command: "if command -v reeds-task-hook >/dev/null 2>&1; then reeds-task-hook --agent claude; else printf '{}\\n'; fi",
      timeout: 5,
    ),
  ]
}

fn env_defaults_json() -> String {
  json.object([
    #("REEDS_PREFIX", json.string("claude")),
    #("REEDS_PERM_TIMEOUT", json.string("120")),
  ])
  |> json.to_string
}

fn hook_specs_json() -> String {
  json.array(default_specs(), fn(spec) {
    let hook_obj =
      json.object([
        #("type", json.string("command")),
        #("command", json.string(spec.command)),
        #("timeout", json.int(spec.timeout)),
      ])
    let entry_fields = case spec.matcher {
      Some(m) -> [
        #("matcher", json.string(m)),
        #("hooks", json.array([hook_obj], fn(x) { x })),
      ]
      None -> [#("hooks", json.array([hook_obj], fn(x) { x }))]
    }
    json.object([
      #("event", json.string(spec.event)),
      #("marker", json.string(spec.marker)),
      #("entry", json.object(entry_fields)),
    ])
  })
  |> json.to_string
}

pub fn merge_json(raw_json: String) -> Result(Option(String), String) {
  case
    proc.merge_claude_settings(raw_json, env_defaults_json(), hook_specs_json())
  {
    Error(reason) -> Error(reason)
    Ok(Ok(updated)) -> Ok(Some(updated))
    Ok(Error(Nil)) -> Ok(None)
  }
}

pub fn sync_file(path: String) -> Result(Bool, String) {
  case simplifile.is_file(path) {
    Ok(False) -> Ok(False)
    Error(err) -> Error(path <> ": " <> simplifile.describe_error(err))
    Ok(True) -> {
      use raw <- result.try(
        simplifile.read(path)
        |> result.map_error(fn(err) {
          path <> ": " <> simplifile.describe_error(err)
        }),
      )
      use maybe_updated <- result.try(merge_json(raw))
      case maybe_updated {
        None -> Ok(False)
        Some(content) -> {
          use _ <- result.try(proc.atomic_write(path, content))
          Ok(True)
        }
      }
    }
  }
}

pub fn main() -> Nil {
  let targets = case argv.load().arguments {
    [] ->
      case envoy.get("HOME") {
        Ok("") | Error(_) -> {
          io.println_error("reeds-claude-hooks: HOME is not set")
          proc.halt(1)
          []
        }
        Ok(home) -> [
          home <> "/.claude/settings.json",
          home <> "/.claude-personal/settings.json",
        ]
      }
    paths -> paths
  }
  let failures =
    list.filter_map(targets, fn(path) {
      case sync_file(path) {
        Ok(True) -> {
          io.println("reeds-claude-hooks: updated " <> path)
          Error(Nil)
        }
        Ok(False) -> Error(Nil)
        Error(reason) -> {
          io.println_error("reeds-claude-hooks: " <> reason)
          Ok(reason)
        }
      }
    })
  case failures {
    [] -> Nil
    _ -> proc.halt(1)
  }
}
