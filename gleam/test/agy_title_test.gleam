import agy_pane_title.{HookPayload}
import agy_title.{Payload}
import dots/env

pub fn env_base_name_test() {
  assert env.base_name("/Users/niels/.claude/") == ".claude"
  assert env.base_name("https://github.com/a/b/tree/feat/foo/") == "foo"
  assert env.base_name("") == ""
}

pub fn agy_title_formats_state_and_fallback_test() {
  assert agy_title.format_title(Payload(
      "Setting up usage",
      "working",
      "",
      "",
      "",
    ))
    == "agy ● Setting up usage"
  assert agy_title.format_title(Payload("", "reviewing", "/repo/dots/", "", ""))
    == "agy ? dots"
  assert agy_title.format_title(Payload("", "error", "", "", "")) == "agy !"
  assert agy_title.format_title(Payload("", "idle", "", "", "/work/api"))
    == "agy ✓ api"
}

pub fn agy_pane_title_strips_filler_urls_and_logs_test() {
  assert agy_pane_title.format_title(HookPayload(
      "PreInvocation",
      "please can you inspect https://github.com/nusje2000/dots/tree/feat/single-session-tmux?",
      "/repo/dots",
    ))
    == "agy ● inspect single-session-tmux"

  assert agy_pane_title.format_title(HookPayload(
      "Stop",
      "[disconnected]\n=== log ===\ncan we also reload our local config?",
      "/repo/dots",
    ))
    == "agy ✓ can we also reload our local config"

  assert agy_pane_title.format_title(HookPayload(
      "PreInvocation",
      "check\t(https://github.com/a/b/pull/42)",
      "/repo/dots",
    ))
    == "agy ● check (42)"

  assert agy_pane_title.format_title(HookPayload("Stop", "", "/repo/dots"))
    == "agy ✓ dots"

  // Explicit JSON null fields decode cleanly
  assert agy_title.parse_payload(
      "{\"conversation_title\":null,\"agent_state\":null,\"workspace\":null,\"cwd\":null}",
    )
    == Ok(Payload("", "idle", "", "", ""))
  assert agy_pane_title.parse_payload(
      "{\"hookEventName\":null,\"lastUserInput\":null,\"cwd\":null}",
    )
    == Ok(HookPayload("", "", ""))
}
