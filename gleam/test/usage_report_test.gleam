import dots/ansi.{Foam, Gold, Love}
import gleam/option.{None, Some}
import usage_report.{Agy, Claude, Usage}

pub fn pct_color_and_format_pane_usage_test() {
  assert usage_report.pct_color(47) == Foam
  assert usage_report.pct_color(70) == Gold
  assert usage_report.pct_color(90) == Love

  assert usage_report.format_pane_usage(Some(47), Some(1.25))
    == "#[fg=#9ccfd8]47%#[default] #[fg=#908caa]$1.25#[default]"
  assert usage_report.format_pane_usage(Some(105), Some(12.34))
    == "#[fg=#eb6f92]100%#[default] #[fg=#908caa]$12.3#[default]"
  assert usage_report.format_pane_usage(Some(30), Some(0.0))
    == "#[fg=#9ccfd8]30%#[default]"
  assert usage_report.format_pane_usage(None, None) == ""
}

pub fn claude_account_and_safe_id_test() {
  assert usage_report.claude_account(None) == "work"
  assert usage_report.claude_account(Some("")) == "work"
  assert usage_report.claude_account(Some("/Users/niels/.claude/")) == "work"
  assert usage_report.claude_account(Some("/Users/niels/.claude-personal"))
    == "personal"
  assert usage_report.safe_id("../sess_123-ab!") == "sess_123-ab"
}

pub fn parse_usage_claude_and_agy_test() {
  let claude_json =
    "{\"session_id\":\"s1\",\"context_window\":{\"used_percentage\":47.4},\"cost\":{\"total_cost_usd\":1.25}}"
  assert usage_report.parse_usage(Claude, claude_json)
    == Ok(Usage(session_id: "s1", pct: Some(47), cost: Some(1.25)))

  let agy_json =
    "{\"context_window\":{\"used_percentage\":31},\"cost\":{\"total_usd\":0.42}}"
  assert usage_report.parse_usage(Agy, agy_json)
    == Ok(Usage(session_id: "", pct: Some(31), cost: Some(0.42)))

  assert usage_report.parse_usage(Claude, "not json") == Error(Nil)

  // Explicit JSON nulls must not fail decoding
  let null_json = "{\"session_id\":null,\"context_window\":null,\"cost\":null}"
  assert usage_report.parse_usage(Claude, null_json)
    == Ok(Usage(session_id: "", pct: None, cost: None))
}
