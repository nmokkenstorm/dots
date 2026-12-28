import gleam/option.{None, Some}
import gleam/string
import reeds_claude_hooks
import reeds_name
import reeds_pane_bind.{Bind, Clear, HookInput, ModeBind, ModeClear, Noop}

pub fn reeds_name_deterministic_and_valid_test() {
  let names = ["Alice", "Jean-Pierre", "Ada"]
  let a = reeds_name.name_from_list("sess-123", names)
  let b = reeds_name.name_from_list("sess-123", names)
  assert a == b
  assert string.contains(a, "-")
  assert reeds_name.name_from_list("sess-123", []) != ""
}

pub fn reeds_pane_bind_lifecycle_test() {
  let make_suffix = fn(seed) { "quiet-" <> seed }

  // Bind from Antigravity conversationId
  assert reeds_pane_bind.plan(
      ModeBind,
      None,
      "%12",
      None,
      None,
      HookInput("SessionStart", "", "conv1"),
      None,
      make_suffix,
    )
    == Bind("agy-quiet-conv1")

  // Preserve manual @reeds_name override
  assert reeds_pane_bind.plan(
      ModeBind,
      Some("claude"),
      "%12",
      Some("crate"),
      None,
      HookInput("SessionStart", "sess1", ""),
      None,
      make_suffix,
    )
    == Noop

  // Clear auto-bound name on SessionEnd
  assert reeds_pane_bind.plan(
      ModeBind,
      None,
      "%12",
      Some("agy-quiet-conv1"),
      Some("agy-quiet-conv1"),
      HookInput("SessionEnd", "", "conv1"),
      None,
      make_suffix,
    )
    == Clear(unset_name: True)

  // Manual override is never cleared even if @reeds_auto_name lingered
  assert reeds_pane_bind.plan(
      ModeClear,
      None,
      "%12",
      Some("crate"),
      Some("agy-quiet-conv1"),
      HookInput("", "", ""),
      None,
      make_suffix,
    )
    == Clear(unset_name: False)

  // Invalid pane is a noop
  assert reeds_pane_bind.plan(
      ModeBind,
      Some("claude"),
      "main:0.0",
      None,
      None,
      HookInput("SessionStart", "sess1", ""),
      None,
      make_suffix,
    )
    == Noop
}

pub fn reeds_pane_bind_parses_claude_and_agy_json_test() {
  assert reeds_pane_bind.parse_hook_input(
      "{\"hookEventName\":\"SessionStart\",\"conversationId\":\"c-42\"}",
    )
    == HookInput("SessionStart", "", "c-42")
  assert reeds_pane_bind.parse_hook_input(
      "{\"hook_event_name\":\"SessionEnd\",\"session_id\":\"s-99\"}",
    )
    == HookInput("SessionEnd", "s-99", "")
}

pub fn reeds_pane_bind_parse_args_test() {
  assert reeds_pane_bind.parse_args([]) == Ok(#(ModeBind, None))
  assert reeds_pane_bind.parse_args(["--clear"]) == Ok(#(ModeClear, None))
  assert reeds_pane_bind.parse_args(["--agent", "agy"])
    == Ok(#(ModeBind, Some("agy")))
  assert reeds_pane_bind.parse_args(["--cler"])
    == Error("unknown argument: --cler")
  assert reeds_pane_bind.parse_args(["--agent"])
    == Error("missing value for --agent")
  assert reeds_pane_bind.parse_args(["--agent", ""])
    == Error("missing value for --agent")
}

pub fn reeds_claude_hooks_merges_idempotently_test() {
  let initial =
    "{\"env\":{\"REEDS_SENDER\":\"claude-main\"},\"hooks\":{\"Stop\":[{\"matcher\":\"\",\"hooks\":[{\"type\":\"command\",\"command\":\"peon.sh\"}]}]}}"
  let assert Ok(Some(updated)) = reeds_claude_hooks.merge_json(initial)
  assert string.contains(updated, "REEDS_PREFIX")
  assert string.contains(updated, "REEDS_PERM_TIMEOUT")
  assert string.contains(updated, "reeds-pane-bind")
  assert string.contains(updated, "reeds-hook-claude-perm")
  assert string.contains(updated, "reeds-hook-chat-stop")
  assert string.contains(updated, "peon.sh")

  // Second pass is a no-op
  let assert Ok(None) = reeds_claude_hooks.merge_json(updated)
}
