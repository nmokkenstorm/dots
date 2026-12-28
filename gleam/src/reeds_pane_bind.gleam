//// reeds-pane-bind: bind or clear @reeds_name on the current tmux pane from hook stdin.

import argv
import dots/proc
import dots/tmux
import envoy
import gleam/bool
import gleam/dynamic/decode
import gleam/io
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import reeds_name

const opt_name = "@reeds_name"

const opt_auto = "@reeds_auto_name"

pub type Mode {
  ModeBind
  ModeClear
}

pub type HookInput {
  HookInput(event: String, session_id: String, conversation_id: String)
}

pub type Action {
  Bind(name: String)
  Clear(unset_name: Bool)
  Noop
}

pub fn main() -> Nil {
  case parse_args(argv.load().arguments) {
    Error(msg) -> {
      io.println_error("reeds-pane-bind: " <> msg)
      io.println("{}")
      proc.halt(1)
    }
    Ok(#(mode, explicit_agent)) -> {
      bind_current_pane(mode, explicit_agent)
      io.println("{}")
    }
  }
}

fn bind_current_pane(mode: Mode, explicit_agent: Option(String)) -> Nil {
  case tmux.current_pane() {
    None -> Nil
    Some(pane_id) -> bind_pane(pane_id, mode, explicit_agent)
  }
}

fn bind_pane(
  pane_id: String,
  mode: Mode,
  explicit_agent: Option(String),
) -> Nil {
  use <- bool.guard(when: !is_valid_pane(pane_id), return: Nil)
  let input = case mode {
    ModeClear -> HookInput("", "", "")
    ModeBind -> parse_hook_input(proc.read_stdin())
  }
  let current = tmux.show_pane_option(pane_id, opt_name)
  let auto_name = tmux.show_pane_option(pane_id, opt_auto)
  let env_session = envoy.get("CLAUDE_CODE_SESSION_ID") |> option.from_result
  plan(
    mode,
    explicit_agent,
    pane_id,
    current,
    auto_name,
    input,
    env_session,
    reeds_name.name_for,
  )
  |> apply_action(pane_id, _)
}

fn apply_action(pane_id: String, action: Action) -> Nil {
  case action {
    Noop -> Nil
    Clear(unset_name) -> clear_pane_options(pane_id, unset_name)
    Bind(name) -> {
      let _ = tmux.set_pane_option(pane_id, opt_name, name)
      let _ = tmux.set_pane_option(pane_id, opt_auto, name)
      Nil
    }
  }
}

fn clear_pane_options(pane_id: String, unset_name: Bool) -> Nil {
  case unset_name {
    True -> {
      let _ = tmux.unset_pane_option(pane_id, opt_name)
      Nil
    }
    False -> Nil
  }
  let _ = tmux.unset_pane_option(pane_id, opt_auto)
  Nil
}

pub fn parse_args(
  args: List(String),
) -> Result(#(Mode, Option(String)), String) {
  parse_args_loop(args, ModeBind, None)
}

fn parse_args_loop(
  args: List(String),
  mode: Mode,
  agent: Option(String),
) -> Result(#(Mode, Option(String)), String) {
  case args {
    [] -> Ok(#(mode, agent))
    ["--clear", ..rest] -> parse_args_loop(rest, ModeClear, agent)
    ["--agent"] -> Error("missing value for --agent")
    ["--agent", value, ..rest] -> {
      use <- bool.guard(
        when: string.trim(value) == "",
        return: Error("missing value for --agent"),
      )
      parse_args_loop(rest, mode, Some(value))
    }
    [arg, ..] -> Error("unknown argument: " <> arg)
  }
}

pub fn parse_hook_input(raw: String) -> HookInput {
  let trimmed = string.trim(raw)
  case trimmed {
    "" -> HookInput("", "", "")
    _ -> {
      let decoder = {
        use hook_camel <- decode.optional_field(
          "hookEventName",
          None,
          decode.optional(decode.string),
        )
        use hook_snake <- decode.optional_field(
          "hook_event_name",
          None,
          decode.optional(decode.string),
        )
        use session_id <- decode.optional_field(
          "session_id",
          None,
          decode.optional(decode.string),
        )
        use conversation_id <- decode.optional_field(
          "conversationId",
          None,
          decode.optional(decode.string),
        )
        let event =
          option.or(hook_camel, hook_snake)
          |> option.map(string.trim)
          |> option.unwrap("")
        decode.success(HookInput(
          event:,
          session_id: option.unwrap(session_id, "") |> string.trim,
          conversation_id: option.unwrap(conversation_id, "") |> string.trim,
        ))
      }
      json.parse(trimmed, decoder) |> result.unwrap(HookInput("", "", ""))
    }
  }
}

pub fn is_valid_pane(pane: String) -> Bool {
  case string.starts_with(pane, "%") {
    False -> False
    True -> {
      let digits = string.drop_start(pane, 1)
      digits != ""
      && digits
      |> string.to_graphemes
      |> list.all(string.contains("0123456789", _))
    }
  }
}

pub fn plan(
  mode: Mode,
  explicit_agent: Option(String),
  pane_id: String,
  current_name: Option(String),
  auto_name: Option(String),
  input: HookInput,
  env_session: Option(String),
  derive_name: fn(String) -> String,
) -> Action {
  use <- bool.guard(when: !is_valid_pane(pane_id), return: Noop)
  case mode == ModeClear || input.event == "SessionEnd" {
    True -> plan_clear(current_name, auto_name)
    False ->
      plan_bind(
        explicit_agent,
        pane_id,
        current_name,
        auto_name,
        input,
        env_session,
        derive_name,
      )
  }
}

fn plan_clear(
  current_name: Option(String),
  auto_name: Option(String),
) -> Action {
  case auto_name {
    None -> Noop
    Some(a) -> Clear(unset_name: current_name == Some(a) && a != "")
  }
}

fn plan_bind(
  explicit_agent: Option(String),
  pane_id: String,
  current_name: Option(String),
  auto_name: Option(String),
  input: HookInput,
  env_session: Option(String),
  derive_name: fn(String) -> String,
) -> Action {
  use <- bool.guard(
    when: has_manual_override(current_name, auto_name),
    return: Noop,
  )
  let agent = resolve_agent(explicit_agent, input, env_session)
  let seed = resolve_seed(pane_id, input, env_session)
  let suffix = case reeds_name.sanitize_segment(derive_name(seed), 48) {
    "" -> "p" <> string.drop_start(pane_id, 1)
    clean -> clean
  }
  case reeds_name.sanitize_segment(agent <> "-" <> suffix, 48) {
    "" -> Noop
    name -> Bind(name:)
  }
}

fn has_manual_override(
  current_name: Option(String),
  auto_name: Option(String),
) -> Bool {
  // Preserve manual `tmux set -p @reeds_name ...` overrides.
  case current_name, auto_name {
    Some(c), Some(a) if c != "" && c != a -> True
    Some(c), None if c != "" -> True
    _, _ -> False
  }
}

fn resolve_agent(
  explicit: Option(String),
  input: HookInput,
  env_session: Option(String),
) -> String {
  let raw = case explicit |> option.map(string.trim) {
    Some(value) if value != "" -> value
    _ ->
      case input.conversation_id != "", input.session_id != "" {
        True, _ -> "agy"
        False, True -> "claude"
        False, False ->
          case env_session |> option.map(string.trim) {
            Some(v) if v != "" -> "claude"
            _ -> "agent"
          }
      }
  }
  case reeds_name.sanitize_segment(raw, 24) {
    "" -> "agent"
    clean -> clean
  }
}

fn resolve_seed(
  pane_id: String,
  input: HookInput,
  env_session: Option(String),
) -> String {
  case input.session_id, input.conversation_id {
    s, _ if s != "" -> s
    _, c if c != "" -> c
    _, _ ->
      case env_session |> option.map(string.trim) {
        Some(v) if v != "" -> v
        _ -> "pane-" <> string.drop_start(pane_id, 1)
      }
  }
}
