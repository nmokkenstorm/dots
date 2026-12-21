import dots/ansi.{Foam, NoColor, TrueColor}
import gleam/string

pub fn sanitize_strips_controls_and_escapes_test() {
  assert ansi.sanitize("Hello\u{1b}[31m\nWorld\t!") == "Hello[31m World !"
}

pub fn display_width_and_truncate_test() {
  assert ansi.display_width("abc") == 3
  assert ansi.display_width("日本語") == 6
  assert ansi.display_width("a日b") == 4
  assert ansi.display_width("✅") == 2
  assert ansi.display_width("⚠️") == 2
  assert ansi.display_width("󰢮") == 1
  assert ansi.truncate("日本語テスト", 5) == "日本…"
  assert ansi.truncate("short", 10) == "short"
}

pub fn render_line_truecolor_vs_nocolor_test() {
  let line = ansi.plain([ansi.span("TEAL", Foam, True)])
  let color = ansi.render_line(line, 20, TrueColor)
  let plain = ansi.render_line(line, 20, NoColor)
  assert string.contains(color, "\u{1b}[1;38;2;156;207;216mTEAL\u{1b}[0m")
  assert plain == "\u{1b}[1mTEAL\u{1b}[0m"
}
