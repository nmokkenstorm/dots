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

pub fn parse_snapshots_and_diff_test() {
  let raw =
    "%1\t/repo\t2.1.45\t#c4a7e7\t#191724\t\t\t~/repo\tclaude\n"
    <> "%2\t/repo\tnvim\t\t\t\t\t\t\n"

  let snapshots = pane.parse_snapshots(raw)
  assert snapshots
    == [
      PaneSnapshot(
        id: "%1",
        path: "/repo",
        command: "2.1.45",
        color: "#c4a7e7",
        text: "#191724",
        prefix: "",
        git: "",
        dir: "~/repo",
        cmd: "claude",
      ),
      PaneSnapshot(
        id: "%2",
        path: "/repo",
        command: "nvim",
        color: "",
        text: "",
        prefix: "",
        git: "",
        dir: "",
        cmd: "",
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
    ]
}
