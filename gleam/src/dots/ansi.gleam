//// Shared Rose Pine ANSI styling, NO_COLOR support, sanitization, and Unicode cell-width clipping.

import envoy
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

pub type ColorMode {
  TrueColor
  NoColor
}

pub type Color {
  Default
  Text
  Subtle
  Muted
  Foam
  Gold
  Iris
  Pine
  Love
  Surface
}

pub type Span {
  Span(text: String, fg: Color, bg: Color, bold: Bool, dim: Bool)
}

pub type Line {
  Line(spans: List(Span), selected: Bool, raw_prefix: Option(#(String, Int)))
}

pub fn color_mode() -> ColorMode {
  case envoy.get("NO_COLOR") {
    Ok(value) if value != "" -> NoColor
    _ -> TrueColor
  }
}

pub fn plain(spans: List(Span)) -> Line {
  Line(spans, False, None)
}

pub fn span(text: String, fg: Color, bold: Bool) -> Span {
  Span(text, fg, Default, bold, False)
}

pub fn dim(text: String, fg: Color) -> Span {
  Span(text, fg, Default, False, True)
}

pub fn rule(width: Int) -> Line {
  plain([dim(" " <> string.repeat("─", int.max(0, width - 2)), Muted)])
}

/// Strip ESC and control characters from untrusted text before terminal output.
pub fn sanitize(text: String) -> String {
  text
  |> string.to_utf_codepoints
  |> list.filter_map(fn(cp) {
    let code = string.utf_codepoint_to_int(cp)
    case code {
      9 | 10 | 13 -> Ok(space_cp())
      c if c < 32 || c == 127 || { c >= 128 && c <= 159 } -> Error(Nil)
      _ -> Ok(cp)
    }
  })
  |> string.from_utf_codepoints
}

fn space_cp() -> UtfCodepoint {
  let assert Ok(cp) = string.utf_codepoint(32)
  cp
}

/// Terminal cell width of a string (wide CJK/emoji = 2, combining/ZWJ = 0, normal = 1).
pub fn display_width(text: String) -> Int {
  text
  |> string.to_graphemes
  |> list.fold(0, fn(acc, g) { acc + grapheme_width(g) })
}

pub fn truncate(text: String, max_width: Int) -> String {
  case display_width(text) <= max_width {
    True -> text
    False ->
      case max_width <= 1 {
        True -> slice_width(text, int.max(0, max_width))
        False -> slice_width(text, max_width - 1) <> "…"
      }
  }
}

pub fn slice_width(text: String, max_width: Int) -> String {
  slice_width_acc(string.to_graphemes(text), max_width, [])
  |> list.reverse
  |> string.concat
}

pub fn clip_spans(spans: List(Span), remaining: Int) -> List(Span) {
  case spans, remaining {
    [], _ -> []
    _, r if r <= 0 -> []
    [first, ..rest], r -> {
      let w = display_width(first.text)
      case w <= r {
        True -> [first, ..clip_spans(rest, r - w)]
        False -> [Span(..first, text: slice_width(first.text, r))]
      }
    }
  }
}

pub fn render_line(line: Line, width: Int, mode: ColorMode) -> String {
  let #(prefix_out, prefix_w) = case line.raw_prefix, mode {
    Some(#(raw, w)), TrueColor if w <= width -> #(raw, w)
    _, _ -> #("", 0)
  }
  let avail = int.max(0, width - prefix_w)
  let clipped = clip_spans(line.spans, avail)
  let visible_w =
    list.fold(clipped, 0, fn(acc, s) { acc + display_width(s.text) })
  let padded = case line.selected && visible_w < avail {
    True ->
      list.append(clipped, [
        Span(
          string.repeat(" ", avail - visible_w),
          Default,
          Surface,
          False,
          False,
        ),
      ])
    False -> clipped
  }
  let rest = case mode {
    TrueColor -> padded |> list.map(emit_truecolor) |> string.concat
    NoColor ->
      case line.selected {
        True ->
          "\u{1b}[7m"
          <> { padded |> list.map(fn(s) { s.text }) |> string.concat }
          <> "\u{1b}[0m"
        False -> padded |> list.map(emit_nocolor) |> string.concat
      }
  }
  prefix_out <> rest
}

fn grapheme_width(g: String) -> Int {
  let cps = string.to_utf_codepoints(g) |> list.map(string.utf_codepoint_to_int)
  case cps {
    [] -> 0
    [first, ..rest] ->
      case list.contains(rest, 0xFE0F) {
        True -> 2
        False -> codepoint_width(first)
      }
  }
}

fn codepoint_width(c: Int) -> Int {
  case c {
    // Combining marks, variation selectors, ZWJ, and Unicode tag characters
    _
      if c == 0x200D
      || { c >= 0x0300 && c <= 0x036F }
      || { c >= 0xFE00 && c <= 0xFE0F }
      || { c >= 0xE0000 && c <= 0xE007F }
    -> 0
    // East Asian Wide / Fullwidth + common emoji/symbol blocks (excluding PUA Nerd Fonts)
    _
      if { c >= 0x1100 && c <= 0x115F }
      || { c >= 0x231A && c <= 0x23FA }
      || { c >= 0x2600 && c <= 0x27BF }
      || { c >= 0x2E80 && c <= 0x9FFF }
      || { c >= 0xAC00 && c <= 0xD7A3 }
      || { c >= 0xF900 && c <= 0xFAFF }
      || { c >= 0xFE10 && c <= 0xFE6F }
      || { c >= 0xFF00 && c <= 0xFF60 }
      || { c >= 0xFFE0 && c <= 0xFFE6 }
      || { c >= 0x1F1E6 && c <= 0x1F1FF }
      || { c >= 0x1F300 && c <= 0x1FAFF }
    -> 2
    _ -> 1
  }
}

fn slice_width_acc(
  graphemes: List(String),
  remaining: Int,
  acc: List(String),
) -> List(String) {
  case graphemes, remaining {
    [], _ -> acc
    _, r if r <= 0 -> acc
    [first, ..rest], r -> {
      let w = grapheme_width(first)
      case w <= r {
        True -> slice_width_acc(rest, r - w, [first, ..acc])
        False -> acc
      }
    }
  }
}

fn emit_truecolor(s: Span) -> String {
  case s.text {
    "" -> ""
    _ -> {
      let codes =
        list.flatten([
          case s.bold {
            True -> ["1"]
            False -> []
          },
          case s.dim {
            True -> ["2"]
            False -> []
          },
          color_code("38;2;", s.fg),
          color_code("48;2;", s.bg),
        ])
      case codes {
        [] -> s.text
        _ ->
          "\u{1b}[" <> string.join(codes, ";") <> "m" <> s.text <> "\u{1b}[0m"
      }
    }
  }
}

fn emit_nocolor(s: Span) -> String {
  case s.text {
    "" -> ""
    _ ->
      case s.bold, s.dim {
        True, _ -> "\u{1b}[1m" <> s.text <> "\u{1b}[0m"
        False, True -> "\u{1b}[2m" <> s.text <> "\u{1b}[0m"
        False, False -> s.text
      }
  }
}

fn color_code(prefix: String, color: Color) -> List(String) {
  case rgb(color) {
    Some(code) -> [prefix <> code]
    None -> []
  }
}

pub fn hex(color: Color) -> String {
  case color {
    Default -> "default"
    Text -> "#e0def4"
    Subtle -> "#908caa"
    Muted -> "#6e6a86"
    Foam -> "#9ccfd8"
    Gold -> "#f6c177"
    Iris -> "#c4a7e7"
    Pine -> "#31748f"
    Love -> "#eb6f92"
    Surface -> "#26233a"
  }
}

fn rgb(color: Color) -> Option(String) {
  case color {
    Default -> None
    Text -> Some("224;222;244")
    Subtle -> Some("144;140;170")
    Muted -> Some("110;106;134")
    Foam -> Some("156;207;216")
    Gold -> Some("246;193;119")
    Iris -> Some("196;167;231")
    Pine -> Some("49;116;143")
    Love -> Some("235;111;146")
    Surface -> Some("38;35;58")
  }
}
