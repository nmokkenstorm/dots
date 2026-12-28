import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import panebar/reeds_reaper.{ReedsPane}
import reeds_claude_hooks
import reeds_name
import reeds_pane_bind.{Bind, Clear, HookInput, ModeBind, ModeClear, Noop}
import reeds_task_hook.{ExistingProject, HookPayload, RepoInfo}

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

pub fn reeds_task_hook_repo_and_project_plan_test() {
  let info =
    reeds_task_hook.derive_repo_info(
      "/Users/niels/Developer/mokkenstorm-dev/reeds/main",
      Some("/Users/niels/Developer/mokkenstorm-dev/reeds/main"),
      Some("/Users/niels/Developer/mokkenstorm-dev/reeds"),
      Some("main"),
      Some("git@github.com:nmokkenstorm/reeds.git"),
      "/Users/niels",
    )
  assert info.slug == "reeds"
  assert info.repo == Some("nmokkenstorm/reeds")
  assert info.prefixes == ["gh.pr.reeds", "gh.run.reeds", "task.reeds"]

  // Missing project is created with default_agent and chat_topic
  let assert Some(pub1) =
    reeds_task_hook.plan_project(info, "agy-wise-knudsen", [], [])
  assert pub1.topic == "reeds.project.reeds"
  assert string.contains(
    pub1.body_json,
    "\"default_agent\":\"agy-wise-knudsen\"",
  )

  // Existing project with custom prefixes keeps prefixes intact when binding offline agent
  let existing = [
    ExistingProject(
      slug: "reeds",
      name: "reeds",
      repo: Some("nmokkenstorm/reeds"),
      worktree: None,
      prefixes: ["gh.pr.reeds", "agents"],
      default_agent: None,
      chat_topic: "chat.reeds",
    ),
  ]
  let assert Some(pub2) =
    reeds_task_hook.plan_project(info, "agy-wise-knudsen", existing, [])
  assert string.contains(
    pub2.body_json,
    "\"prefixes\":[\"gh.pr.reeds\",\"agents\"]",
  )
  assert string.contains(
    pub2.body_json,
    "\"chat_topic\":\"chat.agy-wise-knudsen\"",
  )

  // Existing project whose default_agent is currently online is not overwritten
  let online = [
    ExistingProject(
      slug: "reeds",
      name: "reeds",
      repo: Some("nmokkenstorm/reeds"),
      worktree: Some("/Users/niels/Developer/mokkenstorm-dev/reeds/main"),
      prefixes: ["gh.pr.reeds"],
      default_agent: Some("claude-bright-monica"),
      chat_topic: "chat.claude-bright-monica",
    ),
  ]
  assert reeds_task_hook.plan_project(info, "agy-wise-knudsen", online, [
      "claude-bright-monica",
    ])
    == None
}

pub fn reeds_task_hook_task_plan_test() {
  let info = RepoInfo("crate", None, Some("/repo/crate"), Some("main"), [])
  let running =
    reeds_task_hook.plan_task(
      HookPayload("PreInvocation", "", "c1", "/repo/crate", "please fix login"),
      Some("%19"),
      "agy-sharp-vickie",
      info,
      None,
      None,
    )
  let assert reeds_task_hook.PublishTask(topic, body, "status", title) = running
  assert topic == "task.crate.agy-sharp-vickie"
  assert title == "fix login"
  assert string.contains(body, "\"state\":\"running\"")
  assert string.contains(body, "\"tmux_pane\":\"%19\"")

  // Stop preserves stored title when prompt is empty (Claude Stop) and marks waiting
  let waiting =
    reeds_task_hook.plan_task(
      HookPayload("Stop", "s1", "", "/repo/crate", ""),
      Some("%19"),
      "agy-sharp-vickie",
      info,
      Some("task.crate.agy-sharp-vickie"),
      Some("fix login"),
    )
  let assert reeds_task_hook.PublishTask(_, stop_body, "status", "fix login") =
    waiting
  assert string.contains(stop_body, "\"state\":\"waiting\"")

  // SessionEnd tombstones active task topic
  assert reeds_task_hook.plan_task(
      HookPayload("SessionEnd", "s1", "", "/repo/crate", ""),
      Some("%19"),
      "agy-sharp-vickie",
      info,
      Some("task.crate.agy-sharp-vickie"),
      Some("fix login"),
    )
    == reeds_task_hook.FinishTask("task.crate.agy-sharp-vickie")
}

pub fn panebar_reeds_reaper_test() {
  let previous =
    dict.from_list([
      #("%19", "task.crate.agy-sharp-vickie"),
      #("%99", "task.dots.claude-old-gone"),
    ])
  let panes = [
    // Exited back to zsh: clear auto-bound pane options and tombstone task
    ReedsPane(
      id: "%19",
      command: "zsh",
      reeds_name: "agy-sharp-vickie",
      reeds_auto_name: "agy-sharp-vickie",
      reeds_task_topic: "task.crate.agy-sharp-vickie",
    ),
    // Active claude pane: keep tracking
    ReedsPane(
      id: "%1",
      command: "2.1.358",
      reeds_name: "claude-bright-monica",
      reeds_auto_name: "claude-bright-monica",
      reeds_task_topic: "task.reeds.claude-bright-monica",
    ),
  ]

  let res = reeds_reaper.plan_reap(previous, panes)
  assert res.done_topics
    == ["task.dots.claude-old-gone", "task.crate.agy-sharp-vickie"]
  assert dict.to_list(res.next_tracked)
    == [#("%1", "task.reeds.claude-bright-monica")]
  assert list.contains(res.tmux_args, "@reeds_name")
  assert list.contains(res.tmux_args, "@reeds_task_topic")
}
