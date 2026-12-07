import panebar/git.{GitStatus}

pub fn parse_clean_branch_test() {
  let out =
    "# branch.oid 1234567890abcdef
# branch.head main
# branch.upstream origin/main
# branch.ab +0 -0
"
  assert git.parse_porcelain_v2(out)
    == GitStatus(branch: "main", dirty: False, ahead: 0, behind: 0)
}

pub fn parse_dirty_ahead_behind_test() {
  let out =
    "# branch.oid 1234567890abcdef
# branch.head feat/pane#1
# branch.ab +3 -2
1 .M N... 100644 100644 100644 abc def file.gleam
"
  let parsed = git.parse_porcelain_v2(out)
  assert parsed
    == GitStatus(branch: "feat/pane#1", dirty: True, ahead: 3, behind: 2)
  assert git.format(parsed)
    == "#[fg=#c4a7e7]feat/pane##1 #[fg=#f6c177]* #[fg=#eb6f92]↓2 #[fg=#9ccfd8]↑3#[default]"
}

pub fn parse_detached_head_test() {
  let out =
    "# branch.oid deadbeef12345678
# branch.head (detached)
"
  assert git.parse_porcelain_v2(out)
    == GitStatus(branch: "deadbee", dirty: False, ahead: 0, behind: 0)
}
