//// Pure presentation: Rose Pine 3-zone TUI with scrolling queue, pinned inspector, cover art, and NO_COLOR support.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import teal_review/art.{type Art, type ImageMode, HalfBlockArt, Kitty, KittyArt}
import teal_review/input
import teal_review/queue.{type Item, MixHeader, Play}
import teal_review/row.{type Mix, type Row}
import teal_review/term.{type ColorMode, type Size, NoColor, TrueColor}
import teal_review/time.{type LocalTime}

type Color {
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

type Span {
  Span(text: String, fg: Color, bg: Color, bold: Bool, dim: Bool)
}

type Line {
  Line(spans: List(Span), selected: Bool, raw_prefix: Option(#(String, Int)))
}

type FrameLayout {
  FrameLayout(lines: List(Line), inspector_row: Option(Int))
}

/// Render a full screen frame clipped to the terminal size.
pub fn frame(
  all: List(Item),
  cursor: Int,
  message: String,
  size: Size,
  now: LocalTime,
  parse_time: fn(String) -> Option(LocalTime),
  color_mode: ColorMode,
  img_mode: ImageMode,
  thumb: Option(Art),
) -> String {
  let width = int.max(0, size.columns - 1)
  let max_rows = int.max(0, size.rows - 1)
  let active_art = case width >= 60 && max_rows >= 13 {
    True -> thumb
    False -> None
  }
  let built =
    layout(all, cursor, message, width, max_rows, now, parse_time, active_art)
  let body =
    built.lines
    |> list.take(max_rows)
    |> list.map(render_line(_, width, color_mode))
    |> string.join("\r\n")
  let kitty_reset = case img_mode {
    Kitty(in_tmux) -> art.kitty_clear(in_tmux)
    _ -> ""
  }
  let kitty_draw = case active_art, built.inspector_row {
    Some(KittyArt(png_b64, in_tmux)), Some(row_idx)
      if row_idx + art.thumb_rows <= max_rows
    ->
      "\u{1b}["
      <> int.to_string(row_idx + 1)
      <> ";3H"
      <> art.kitty_transmit(png_b64, art.thumb_cols, art.thumb_rows, in_tmux)
    _, _ -> ""
  }
  kitty_reset <> "\u{1b}[H\u{1b}[2J" <> body <> kitty_draw
}

/// Plain text of every rendered line (without ANSI codes), useful for assertions.
pub fn plain_lines(
  all: List(Item),
  cursor: Int,
  message: String,
  size: Size,
  now: LocalTime,
  parse_time: fn(String) -> Option(LocalTime),
) -> List(String) {
  let width = int.max(0, size.columns - 1)
  let max_rows = int.max(0, size.rows - 1)
  layout(all, cursor, message, width, max_rows, now, parse_time, None).lines
  |> list.take(max_rows)
  |> list.map(fn(line) {
    line.spans
    |> clip_spans(width)
    |> list.map(fn(s) { s.text })
    |> string.concat
  })
}

/// Strip ESC and control characters from untrusted metadata before terminal output.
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

fn grapheme_width(g: String) -> Int {
  case string.to_utf_codepoints(g) {
    [] -> 0
    [first, ..] -> codepoint_width(string.utf_codepoint_to_int(first))
  }
}

fn codepoint_width(c: Int) -> Int {
  case c {
    // Combining marks, variation selectors, zero-width joiners
    _
      if c == 0x200D
      || { c >= 0x0300 && c <= 0x036F }
      || { c >= 0xFE00 && c <= 0xFE0F }
    -> 0
    // East Asian Wide / Fullwidth + emoji blocks
    _
      if { c >= 0x1100 && c <= 0x115F }
      || { c >= 0x2E80 && c <= 0x9FFF }
      || { c >= 0xAC00 && c <= 0xD7A3 }
      || { c >= 0xF900 && c <= 0xFAFF }
      || { c >= 0xFE10 && c <= 0xFE6F }
      || { c >= 0xFF00 && c <= 0xFF60 }
      || { c >= 0xFFE0 && c <= 0xFFE6 }
      || c >= 0x1F300
    -> 2
    _ -> 1
  }
}

fn slice_width(text: String, max_width: Int) -> String {
  slice_width_acc(string.to_graphemes(text), max_width, [])
  |> list.reverse
  |> string.concat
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

fn layout(
  all: List(Item),
  cursor: Int,
  message: String,
  width: Int,
  max_rows: Int,
  now: LocalTime,
  parse_time: fn(String) -> Option(LocalTime),
  thumb: Option(Art),
) -> FrameLayout {
  case all {
    [] ->
      FrameLayout(
        [
          plain_line([
            span(" TEAL REVIEW", Foam, True),
            span("   all clear", Pine, False),
          ]),
          rule(width),
          plain_line([span("   nothing held, all clear", Subtle, False)]),
          plain_line([dim("   q or Esc to quit", Muted)]),
        ],
        None,
      )
    _ -> {
      let total = list.length(all)
      let clamped = input.clamp(cursor, total)
      let held = queue.held_count(all)
      // Chrome: 2 header + 6 inspector (rule + 5 lines) + 3 footer = 11 rows
      let list_height = int.max(1, max_rows - 11)
      let offset = scroll_offset(clamped, total, list_height)
      let visible =
        all
        |> list.drop(offset)
        |> list.take(list_height)
        |> list.index_map(fn(item, i) {
          let index = offset + i
          format_item(item, index == clamped, width, now, parse_time)
        })
      let pad_count = case max_rows >= 13 {
        True -> int.max(0, list_height - list.length(visible))
        False -> 0
      }
      let padding = list.repeat(plain_line([]), pad_count)
      let raw_inspector = case queue.selected(all, clamped) {
        Some(item) -> inspector_lines(item, now, parse_time)
        None -> list.repeat(plain_line([]), art.thumb_rows)
      }
      let inspector = attach_art(raw_inspector, thumb)
      let inspector_row = 2 + list.length(visible) + pad_count + 1
      FrameLayout(
        list.flatten([
          [header_bar(held, clamped + 1, total, width), rule(width)],
          visible,
          padding,
          [rule(width)],
          inspector,
          [rule(width), status_line(sanitize(message)), footer_line()],
        ]),
        Some(inspector_row),
      )
    }
  }
}

fn attach_art(lines: List(Line), thumb: Option(Art)) -> List(Line) {
  case thumb {
    None -> lines
    Some(KittyArt(_, _)) -> {
      let pad = string.repeat(" ", art.thumb_cols + 4)
      list.map(lines, fn(line) {
        Line(..line, spans: [
          span(pad, Default, False),
          ..strip_lead(line.spans)
        ])
      })
    }
    Some(HalfBlockArt(block_lines)) ->
      list.index_map(lines, fn(line, idx) {
        let prefix = case list.drop(block_lines, idx) |> list.first {
          Ok(art_row) -> Some(#("  " <> art_row <> "  ", art.thumb_cols + 4))
          Error(Nil) ->
            Some(#(string.repeat(" ", art.thumb_cols + 4), art.thumb_cols + 4))
        }
        Line(..line, spans: strip_lead(line.spans), raw_prefix: prefix)
      })
  }
}

fn strip_lead(spans: List(Span)) -> List(Span) {
  case spans {
    [first, ..rest] ->
      case string.starts_with(first.text, "   ") {
        True -> [Span(..first, text: string.drop_start(first.text, 3)), ..rest]
        False -> spans
      }
    [] -> []
  }
}

fn header_bar(held: Int, pos: Int, total: Int, width: Int) -> Line {
  let left_title = " TEAL REVIEW"
  let left_count = "   " <> int.to_string(held) <> " held"
  let right = int.to_string(pos) <> "/" <> int.to_string(total) <> " "
  let gap =
    int.max(
      2,
      width
        - display_width(left_title)
        - display_width(left_count)
        - display_width(right),
    )
  plain_line([
    span(left_title, Foam, True),
    span(left_count, Gold, False),
    span(string.repeat(" ", gap), Default, False),
    dim(right, Muted),
  ])
}

fn format_item(
  item: Item,
  is_selected: Bool,
  width: Int,
  now: LocalTime,
  parse_time: fn(String) -> Option(LocalTime),
) -> Line {
  let bg = case is_selected {
    True -> Surface
    False -> Default
  }
  let gutter = case is_selected {
    True -> Span(" ▎ ", Iris, bg, True, False)
    False -> Span("   ", Default, bg, False, False)
  }
  case item {
    MixHeader(mix, rows) ->
      mix_line(gutter, mix, list.length(rows), bg, width, is_selected)
    Play(row) -> play_line(gutter, row, bg, width, is_selected, now, parse_time)
  }
}

fn mix_line(
  gutter: Span,
  mix: Mix,
  count: Int,
  bg: Color,
  width: Int,
  is_selected: Bool,
) -> Line {
  let label =
    "-- " <> sanitize(mix.title) <> " · " <> int.to_string(count) <> " tracks "
  let dash_count = int.max(0, width - 3 - display_width(label) - 1)
  Line(
    [
      gutter,
      Span(label, Gold, bg, is_selected, False),
      Span(string.repeat("─", dash_count), Muted, bg, False, False),
    ],
    is_selected,
    None,
  )
}

fn play_line(
  gutter: Span,
  row: Row,
  bg: Color,
  width: Int,
  is_selected: Bool,
  now: LocalTime,
  parse_time: fn(String) -> Option(LocalTime),
) -> Line {
  let when = time.short(parse_time(row.played_time), now)
  let track = sanitize(row.track)
  let artists = sanitize(string.join(row.artists, ", "))
  let badge = compact_reason(sanitize(row.reason))
  let badge_w = display_width(badge)
  let show_badge = width >= 48 && badge != ""
  let badge_space = case show_badge {
    True -> badge_w + 3
    False -> 1
  }
  // 3 (gutter) + 6 (time) + 2 (gap) = 11 chars before track
  let avail = int.max(8, width - 11 - badge_space)
  let #(track_text, sep_text, artist_text) =
    fit_track_artist(track, artists, avail)
  let left_len =
    11
    + display_width(track_text)
    + display_width(sep_text)
    + display_width(artist_text)
  let base_spans = [
    gutter,
    Span(when <> "  ", Foam, bg, False, False),
    Span(track_text, Text, bg, is_selected, False),
    Span(sep_text, Muted, bg, False, False),
    Span(artist_text, Subtle, bg, False, False),
  ]
  let spans = case show_badge {
    True -> {
      let pad = int.max(2, width - left_len - badge_w - 1)
      list.append(base_spans, [
        Span(string.repeat(" ", pad), Default, bg, False, False),
        Span(badge <> " ", Gold, bg, False, False),
      ])
    }
    False -> base_spans
  }
  Line(spans, is_selected, None)
}

fn fit_track_artist(
  track: String,
  artists: String,
  avail: Int,
) -> #(String, String, String) {
  case artists {
    "" -> #(truncate(track, avail), "", "")
    _ -> {
      let total = display_width(track) + 3 + display_width(artists)
      case total <= avail {
        True -> #(track, " · ", artists)
        False -> {
          let track_cap = int.max(4, avail * 6 / 10)
          let trimmed_track = truncate(track, track_cap)
          let remaining = avail - display_width(trimmed_track) - 3
          case remaining >= 3 {
            True -> #(trimmed_track, " · ", truncate(artists, remaining))
            False -> #(truncate(track, avail), "", "")
          }
        }
      }
    }
  }
}

fn inspector_lines(
  item: Item,
  now: LocalTime,
  parse_time: fn(String) -> Option(LocalTime),
) -> List(Line) {
  case item {
    MixHeader(mix, rows) -> {
      let count = int.to_string(list.length(rows))
      let url_text = case sanitize(mix.url) {
        "" -> "no url"
        url -> url
      }
      [
        plain_line([span("   " <> sanitize(mix.title), Gold, True)]),
        plain_line([span("   " <> count <> " tracks held", Subtle, False)]),
        plain_line([
          dim("   Batch:  ", Muted),
          span("a/A approves all, r/R rejects all", Text, False),
        ]),
        plain_line([
          dim("   Source: ", Muted),
          span(url_text, Foam, False),
        ]),
        plain_line([]),
      ]
    }
    Play(row) -> {
      let track = sanitize(row.track)
      let artists = sanitize(string.join(row.artists, ", "))
      let length = format_duration(row.duration)
      let reason = case sanitize(row.reason) {
        "" -> "held for review"
        r -> r
      }
      let played = time.full(parse_time(row.played_time), now)
      let client =
        sanitize(row.agent)
        |> string.split(" ")
        |> list.first
        |> result.unwrap("")
      let source = case row.origin |> option.map(sanitize) {
        Some(url) if url != "" -> url
        _ ->
          case client {
            "" -> "no url"
            c -> c
          }
      }
      let artist_line = case artists {
        "" -> plain_line([dim("   " <> length, Muted)])
        a ->
          plain_line([
            span("   " <> a, Subtle, False),
            dim("  (" <> length <> ")", Muted),
          ])
      }
      [
        plain_line([span("   " <> track, Text, True)]),
        artist_line,
        plain_line([
          dim("   Held:   ", Muted),
          span(reason, Gold, False),
        ]),
        plain_line([
          dim("   Played: ", Muted),
          span(played, Foam, False),
        ]),
        plain_line([
          dim("   Source: ", Muted),
          span(source, Subtle, False),
        ]),
      ]
    }
  }
}

fn status_line(message: String) -> Line {
  case message {
    "" -> plain_line([])
    _ -> {
      let color = case
        string.starts_with(message, "approved")
        || string.starts_with(message, "opened")
      {
        True -> Pine
        False ->
          case
            string.starts_with(message, "rejected")
            || string.starts_with(message, "teal-now:")
            || string.starts_with(message, "could not")
          {
            True -> Love
            False -> Subtle
          }
      }
      plain_line([span("   " <> message, color, False)])
    }
  }
}

fn footer_line() -> Line {
  plain_line([
    span("   a", Pine, True),
    dim(" approve  ", Muted),
    span("A", Pine, True),
    dim(" +allow  ", Muted),
    span("r", Love, True),
    dim(" reject  ", Muted),
    span("R", Love, True),
    dim(" +deny  ", Muted),
    span("o", Iris, True),
    dim(" open  ", Muted),
    span("j/k", Iris, True),
    dim(" move  ", Muted),
    span("q", Subtle, True),
    dim(" quit", Muted),
  ])
}

fn rule(width: Int) -> Line {
  let len = int.max(0, width - 2)
  plain_line([dim(" " <> string.repeat("─", len), Muted)])
}

fn format_duration(duration: Option(Int)) -> String {
  case duration {
    Some(seconds) ->
      int.to_string(seconds / 60)
      <> ":"
      <> string.pad_start(int.to_string(seconds % 60), 2, "0")
    None -> "length unknown"
  }
}

/// Shorten verbose classifier reasons so they fit cleanly as a right-aligned tag.
pub fn compact_reason(reason: String) -> String {
  case reason {
    "no confident MusicBrainz match" -> "no MB match"
    "title reads as non-music and nothing matched" -> "non-music"
    other -> truncate(other, 22)
  }
}

pub fn scroll_offset(cursor: Int, total: Int, height: Int) -> Int {
  case total <= height || height <= 0 {
    True -> 0
    False -> int.max(0, int.min(cursor - height / 2, total - height))
  }
}

fn truncate(text: String, max_width: Int) -> String {
  case display_width(text) <= max_width {
    True -> text
    False ->
      case max_width <= 1 {
        True -> slice_width(text, int.max(0, max_width))
        False -> slice_width(text, max_width - 1) <> "…"
      }
  }
}

fn plain_line(spans: List(Span)) -> Line {
  Line(spans, False, None)
}

fn span(text: String, fg: Color, bold: Bool) -> Span {
  Span(text, fg, Default, bold, False)
}

fn dim(text: String, fg: Color) -> Span {
  Span(text, fg, Default, False, True)
}

fn render_line(line: Line, width: Int, color_mode: ColorMode) -> String {
  let #(prefix_out, prefix_w) = case line.raw_prefix, color_mode {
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
  let rest = case color_mode {
    TrueColor ->
      padded
      |> list.map(emit_truecolor)
      |> string.concat
    NoColor -> {
      let plain = padded |> list.map(fn(s) { s.text }) |> string.concat
      case line.selected {
        True -> "\u{1b}[7m" <> plain <> "\u{1b}[0m"
        False ->
          padded
          |> list.map(emit_nocolor)
          |> string.concat
      }
    }
  }
  prefix_out <> rest
}

fn clip_spans(spans: List(Span), remaining: Int) -> List(Span) {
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
          fg_code(s.fg),
          bg_code(s.bg),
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

fn fg_code(color: Color) -> List(String) {
  case rgb(color) {
    Some(code) -> ["38;2;" <> code]
    None -> []
  }
}

fn bg_code(color: Color) -> List(String) {
  case rgb(color) {
    Some(code) -> ["48;2;" <> code]
    None -> []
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
