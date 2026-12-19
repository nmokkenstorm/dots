import gleam/dict
import panebar/pane.{PaneSnapshot, PathData}

pub fn normalize_command_test() {
  assert pane.normalize_command("2.1.45") == "claude"
  assert pane.normalize_command("nvim") == "nvim"
  assert pane.normalize_command("zsh") == "zsh"
}

pub fn shorten_path_test() {
  assert pane.shorten_path("/Users/niels", "/Users/niels") == "~"
  assert pane.shorten_path("/Users/niels/dots", "/Users/niels") == "~/dots"
  assert pane.shorten_path(
      "/Users/niels/Developer/personal/dots",
      "/Users/niels",
    )
    == "~/Developer/personal/dots"
  assert pane.shorten_path(
      "/Users/niels/Developer/personal/dots/.worktrees/panebar",
      "/Users/niels",
    )
    == "~/Developer/p/d/.worktrees/panebar"
}

pub fn space_from_path_test() {
  assert pane.space_from_path("/Users/niels/Developer/acme/api", "/Users/niels")
    == "acme"
  assert pane.space_from_path(
      "/Users/niels/Developer/mokkenstorm-dev/reeds",
      "/Users/niels",
    )
    == "mokkenstorm_dev"
  assert pane.space_from_path(
      "/Users/niels/Developer/globex/web",
      "/Users/niels",
    )
    == "globex"
  assert pane.space_from_path(
      "/Users/niels/Developer/personal/dots",
      "/Users/niels",
    )
    == "personal"
  assert pane.space_from_path("/Users/niels", "/Users/niels") == ""
}

pub fn parse_snapshots_and_diff_test() {
  let raw =
    "%1\t@1\tclaude\t1\t\tmacbook\tmacbook\t/repo\t2.1.45\t#c4a7e7\t#191724\t\t\t~/repo\tclaude\t\t47% $1.20\n"
    <> "%2\t@1\tclaude\t1\t\tmacbook\tmacbook\t/repo\tnvim\t\t\t\t\t\t\t\tstale\n"

  let snapshots = pane.parse_snapshots(raw)
  assert snapshots
    == [
      PaneSnapshot(
        id: "%1",
        window_id: "@1",
        window_name: "claude",
        auto_rename: True,
        pb_auto_name: "",
        pane_title: "macbook",
        host: "macbook",
        path: "/repo",
        command: "2.1.45",
        color: "#c4a7e7",
        text: "#191724",
        prefix: "",
        git: "",
        dir: "~/repo",
        cmd: "claude",
        pr: "",
        usage: "47% $1.20",
      ),
      PaneSnapshot(
        id: "%2",
        window_id: "@1",
        window_name: "claude",
        auto_rename: True,
        pb_auto_name: "",
        pane_title: "macbook",
        host: "macbook",
        path: "/repo",
        command: "nvim",
        color: "",
        text: "",
        prefix: "",
        git: "",
        dir: "",
        cmd: "",
        pr: "",
        usage: "stale",
      ),
    ]

  let by_path =
    dict.from_list([
      #(
        "/repo",
        PathData(
          color: "#c4a7e7",
          text: "#191724",
          prefix: "",
          git: "#[fg=#c4a7e7]main#[default]",
          dir: "~/repo",
          project_label: "repo",
          pr: "",
        ),
      ),
    ])

  let args = pane.diff_tmux_args(snapshots, by_path)
  // Pane %1 only needs @pb_git updated; pane %2 needs color, text, git, dir, cmd (prefix is already "").
  assert args
    == [
      "set-option",
      "-pq",
      "-t",
      "%1",
      "@pb_git",
      "#[fg=#c4a7e7]main#[default]",
      ";",
      "set-option",
      "-pq",
      "-t",
      "%2",
      "@pb_color",
      "#c4a7e7",
      ";",
      "set-option",
      "-pq",
      "-t",
      "%2",
      "@pb_text",
      "#191724",
      ";",
      "set-option",
      "-pq",
      "-t",
      "%2",
      "@pb_git",
      "#[fg=#c4a7e7]main#[default]",
      ";",
      "set-option",
      "-pq",
      "-t",
      "%2",
      "@pb_dir",
      "~/repo",
      ";",
      "set-option",
      "-pq",
      "-t",
      "%2",
      "@pb_cmd",
      "nvim",
      ";",
      "set-option",
      "-pq",
      "-t",
      "%2",
      "@pb_usage",
      "",
    ]
}
