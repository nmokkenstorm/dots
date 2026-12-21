//// Pure presentation for teal-review: 3-zone Rose Pine layout over dots/ansi.

import dots/ansi.{
  type ColorMode, type Line, type Span, Default, Foam, Gold, Iris, Line, Love,
  Muted, Pine, Span, Subtle, Surface, Text, dim, display_width, plain,
  render_line, rule, sanitize, span, truncate,
}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import teal_review/art.{type Art, type ImageMode, HalfBlockArt, Kitty, KittyArt}
import teal_review/input
import teal_review/queue.{type Item, MixHeader, Play}
import teal_review/row.{type Mix, type Row}
import teal_review/term.{type Size}
import teal_review/time.{type LocalTime}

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
    |> ansi.clip_spans(width)
    |> list.map(fn(s) { s.text })
    |> string.concat
  })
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
          plain([
            span(" TEAL REVIEW", Foam, True),
            span("   all clear", Pine, False),
          ]),
          rule(width),
          plain([span("   nothing held, all clear", Subtle, False)]),
          plain([dim("   q or Esc to quit", Muted)]),
        ],
        None,
      )
    _ -> {
      let total = list.length(all)
      let clamped = input.clamp(cursor, total)
      let held = queue.held_count(all)
      let list_height = int.max(1, max_rows - 11)
      let offset = scroll_offset(clamped, total, list_height)
      let visible =
        all
        |> list.drop(offset)
        |> list.take(list_height)
        |> list.index_map(fn(item, i) {
          format_item(item, offset + i == clamped, width, now, parse_time)
        })
      let pad_count = case max_rows >= 13 {
        True -> int.max(0, list_height - list.length(visible))
        False -> 0
      }
      let padding = list.repeat(plain([]), pad_count)
      let raw_inspector = case queue.selected(all, clamped) {
        Some(item) -> inspector_lines(item, now, parse_time)
        None -> list.repeat(plain([]), art.thumb_rows)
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
  let pad_w = art.thumb_cols + 4
  case thumb {
    None -> lines
    Some(KittyArt(_, _)) -> {
      let pad = string.repeat(" ", pad_w)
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
          Ok(art_row) -> Some(#("  " <> art_row <> "  ", pad_w))
          Error(Nil) -> Some(#(string.repeat(" ", pad_w), pad_w))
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
  plain([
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
  bg: ansi.Color,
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
  bg: ansi.Color,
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
    _ ->
      case display_width(track) + 3 + display_width(artists) <= avail {
        True -> #(track, " · ", artists)
        False -> {
          let trimmed = truncate(track, int.max(4, avail * 6 / 10))
          let rem = avail - display_width(trimmed) - 3
          case rem >= 3 {
            True -> #(trimmed, " · ", truncate(artists, rem))
            False -> #(truncate(track, avail), "", "")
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
    MixHeader(mix, rows) -> [
      plain([span("   " <> sanitize(mix.title), Gold, True)]),
      plain([
        span(
          "   " <> int.to_string(list.length(rows)) <> " tracks held",
          Subtle,
          False,
        ),
      ]),
      plain([
        dim("   Batch:  ", Muted),
        span("a/A approves all, r/R rejects all", Text, False),
      ]),
      plain([
        dim("   Source: ", Muted),
        span(
          case sanitize(mix.url) {
            "" -> "no url"
            u -> u
          },
          Foam,
          False,
        ),
      ]),
      plain([]),
    ]
    Play(row) -> {
      let artists = sanitize(string.join(row.artists, ", "))
      let length = format_duration(row.duration)
      let reason = case sanitize(row.reason) {
        "" -> "held for review"
        r -> r
      }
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
        "" -> plain([dim("   " <> length, Muted)])
        a ->
          plain([
            span("   " <> a, Subtle, False),
            dim("  (" <> length <> ")", Muted),
          ])
      }
      [
        plain([span("   " <> sanitize(row.track), Text, True)]),
        artist_line,
        plain([dim("   Held:   ", Muted), span(reason, Gold, False)]),
        plain([
          dim("   Played: ", Muted),
          span(time.full(parse_time(row.played_time), now), Foam, False),
        ]),
        plain([dim("   Source: ", Muted), span(source, Subtle, False)]),
      ]
    }
  }
}

fn status_line(message: String) -> Line {
  case message {
    "" -> plain([])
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
      plain([span("   " <> message, color, False)])
    }
  }
}

fn footer_line() -> Line {
  plain([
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

fn format_duration(duration: Option(Int)) -> String {
  case duration {
    Some(seconds) ->
      int.to_string(seconds / 60)
      <> ":"
      <> string.pad_start(int.to_string(seconds % 60), 2, "0")
    None -> "length unknown"
  }
}
