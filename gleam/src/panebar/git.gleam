//// Pure parser and Rose Pine tmux formatter for `git status --porcelain=v2 --branch`.

import gleam/int
import gleam/list
import gleam/string
import panebar/config

pub type GitStatus {
  GitStatus(branch: String, dirty: Bool, ahead: Int, behind: Int)
}

type Acc {
  Acc(oid: String, head: String, dirty: Bool, ahead: Int, behind: Int)
}

/// Parse `git status --porcelain=v2 --branch` stdout into structured status.
pub fn parse_porcelain_v2(output: String) -> GitStatus {
  let acc =
    output
    |> string.split("\n")
    |> list.fold(
      Acc(oid: "", head: "", dirty: False, ahead: 0, behind: 0),
      step,
    )

  let branch = case acc.head {
    "(detached)" | "" -> string.slice(acc.oid, 0, 7)
    name -> name
  }
  GitStatus(
    branch: branch,
    dirty: acc.dirty,
    ahead: acc.ahead,
    behind: acc.behind,
  )
}

fn step(acc: Acc, line: String) -> Acc {
  case line {
    "" -> acc
    "# branch.oid " <> rest -> Acc(..acc, oid: string.trim(rest))
    "# branch.head " <> rest -> Acc(..acc, head: string.trim(rest))
    "# branch.ab " <> rest -> {
      let #(ahead, behind) = parse_ab(string.trim(rest))
      Acc(..acc, ahead: ahead, behind: behind)
    }
    "#" <> _ -> acc
    _ -> Acc(..acc, dirty: True)
  }
}

fn parse_ab(rest: String) -> #(Int, Int) {
  case string.split(rest, " ") {
    [a, b, ..] -> #(parse_signed_count(a), parse_signed_count(b))
    _ -> #(0, 0)
  }
}

fn parse_signed_count(token: String) -> Int {
  let digits = case token {
    "+" <> n -> n
    "-" <> n -> n
    n -> n
  }
  case int.parse(digits) {
    Ok(n) -> n
    Error(_) -> 0
  }
}

/// Format git status with Rose Pine Main colors for tmux pane borders.
pub fn format(status: GitStatus) -> String {
  case status.branch {
    "" -> ""
    branch -> {
      let base = "#[fg=#c4a7e7]" <> config.escape_tmux(branch)
      let dirty = case status.dirty {
        True -> " #[fg=#f6c177]*"
        False -> ""
      }
      let behind = case status.behind > 0 {
        True -> " #[fg=#eb6f92]↓" <> int.to_string(status.behind)
        False -> ""
      }
      let ahead = case status.ahead > 0 {
        True -> " #[fg=#9ccfd8]↑" <> int.to_string(status.ahead)
        False -> ""
      }
      base <> dirty <> behind <> ahead <> "#[default]"
    }
  }
}
