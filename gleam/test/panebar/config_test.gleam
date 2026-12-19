import gleam/option.{None, Some}
import panebar/config.{ProjectConfig}

pub fn parse_conf_test() {
  let raw =
    "
    # project config
    color = \"#f6c177\"
    prefix = \"API #1\"
    "
  let parsed = config.parse_conf(raw, config.default_color)
  assert parsed
    == ProjectConfig(
      color: "#f6c177",
      text: config.dark_text,
      prefix: "API ##1",
    )
}

pub fn parse_conf_dark_bg_gets_light_text_test() {
  let raw = "color = #31748f\n"
  let parsed = config.parse_conf(raw, config.default_color)
  assert parsed
    == ProjectConfig(color: "#31748f", text: config.light_text, prefix: "")
}

pub fn parse_conf_explicit_text_override_test() {
  let raw =
    "color = #eb6f92
     text = #ffffff
     prefix = 'prod'"
  let parsed = config.parse_conf(raw, config.default_color)
  assert parsed
    == ProjectConfig(color: "#eb6f92", text: "#ffffff", prefix: "prod")
}

pub fn parse_conf_invalid_color_falls_back_test() {
  let raw = "color = not-a-color\n"
  let parsed = config.parse_conf(raw, "#9ccfd8")
  assert parsed.color == "#9ccfd8"
  assert parsed.text == config.dark_text
}

pub fn validate_color_test() {
  assert config.validate_color("#C4A7E7") == Some("#c4a7e7")
  assert config.validate_color("colour245") == Some("colour245")
  assert config.validate_color("colour256") == None
  assert config.validate_color("magenta") == Some("magenta")
  assert config.validate_color("#12345") == None
  assert config.validate_color("zzzzzz") == None
}

pub fn search_dirs_worktree_test() {
  let dirs =
    config.search_dirs(
      "/Users/niels/repo/.worktrees/feat/src",
      Some("/Users/niels/repo/.worktrees/feat"),
      Some("/Users/niels/repo"),
    )
  assert dirs
    == [
      "/Users/niels/repo/.worktrees/feat/src",
      "/Users/niels/repo/.worktrees/feat",
      "/Users/niels/repo",
      "/Users/niels/repo/.worktrees",
      "/Users/niels",
      "/Users",
      "/",
    ]
}

pub fn search_dirs_non_git_test() {
  let dirs = config.search_dirs("/tmp/demo", None, None)
  assert dirs == ["/tmp/demo", "/tmp", "/"]
}
