import panebar/window.{type WindowPane, WindowPane}

fn mk_pane(
  win: String,
  win_name: String,
  auto_rename: Bool,
  pb_auto: String,
  project: String,
  title: String,
  cmd: String,
) -> WindowPane {
  WindowPane(
    window_id: win,
    window_name: win_name,
    auto_rename: auto_rename,
    pb_auto_name: pb_auto,
    project_label: project,
    pane_title: title,
    host: "macbook",
    command: cmd,
  )
}

pub fn collaborate_same_repo_test() {
  assert window.collaborate(["dots", "dots", "dots"]) == "dots"
}

pub fn collaborate_two_repos_test() {
  assert window.collaborate(["cicd-toolkit", "wupdup"]) == "cicd-toolkit+wupdup"
}

pub fn collaborate_many_repos_test() {
  assert window.collaborate(["dots", "reeds", "wupdup", "teal"])
    == "dots+reeds+2"
}

pub fn ssh_host_from_title_test() {
  assert window.ssh_host_from_title("ssh asahi", "macbook") == "asahi"
  assert window.ssh_host_from_title("asahi: spotify-teal · python3", "macbook")
    == "asahi"
  assert window.ssh_host_from_title("agy: fix auth", "macbook") == ""
  assert window.ssh_host_from_title("macbook", "macbook") == ""
}

pub fn diff_window_args_renames_and_respects_manual_override_test() {
  let panes = [
    mk_pane("@1", "claude", True, "", "cicd-toolkit", "macbook", "claude"),
    mk_pane("@1", "claude", True, "", "wupdup", "macbook", "claude"),
    // User manually renamed @2 to "deploy" (auto_rename=False, pb_auto_name="dots")
    mk_pane("@2", "deploy", False, "dots", "dots", "macbook", "zsh"),
    // @3 was previously auto-named "dots" and now has a second repo
    mk_pane("@3", "dots", False, "dots", "dots", "macbook", "nvim"),
    mk_pane("@3", "dots", False, "dots", "reeds", "macbook", "zsh"),
  ]

  let args = window.diff_window_args(panes)
  assert args
    == [
      "rename-window",
      "-t",
      "@1",
      "cicd-toolkit+wupdup",
      ";",
      "set-option",
      "-wq",
      "-t",
      "@1",
      "@pb_auto_name",
      "cicd-toolkit+wupdup",
      ";",
      "rename-window",
      "-t",
      "@3",
      "dots+reeds",
      ";",
      "set-option",
      "-wq",
      "-t",
      "@3",
      "@pb_auto_name",
      "dots+reeds",
    ]
}
