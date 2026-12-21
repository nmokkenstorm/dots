//// Rose Pine zero-curses train watcher over dots/tui and dots/ansi, with optional reeds whisper split.

import dots/ansi.{
  type Color, type ColorMode, type Line, Default, Foam, Gold, Iris, Line, Love,
  Muted, Pine, Span, Subtle, Surface, Text, dim, display_width, plain,
  render_line, rule, sanitize, span,
}
import dots/proc
import dots/tui.{type Size}
import envoy
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import train/model.{
  type Mark, type Status, type Step, type View, Done, Fail, Live, NeedsUser,
  Pending, Skipped,
}
import train/store

pub type WhisperRow {
  WhisperRow(ts_ms: Int, kind: String, topic: String, body: String)
}

pub type WhisperFeed {
  WhisperFeed(
    prefix: String,
    cursor: Int,
    state: String,
    rows: List(WhisperRow),
  )
}

type Badge =
  #(String, String)

@external(erlang, "train_ffi", "format_hms_ms")
fn format_hms_ms(ms: Int) -> String

@external(erlang, "train_ffi", "parse_whispers_page")
fn parse_whispers_page(
  raw: String,
) -> Result(#(Int, Bool, List(#(Int, String, String, String))), Nil)

pub fn run(
  fixed_id: Option(String),
  interval_ms: Int,
  whispers_prefix: Option(String),
) -> Int {
  let color = ansi.color_mode()
  let feed =
    option.map(whispers_prefix, fn(p) { WhisperFeed(p, 0, "init", []) })
  tui.with_raw(fn() {
    loop(fixed_id, interval_ms, color, feed, dict.new(), None, "")
  })
}

fn loop(
  fixed_id: Option(String),
  interval_ms: Int,
  color: ColorMode,
  feed: Option(WhisperFeed),
  prev: Dict(String, Bool),
  selected: Option(Badge),
  last_frame: String,
) -> Int {
  let next_feed = option.map(feed, poll_whispers)
  let views = load_views(fixed_id)
  let waiting = collect_waiting(views)
  let badges =
    list.index_map(waiting, fn(pair, i) { #(#(pair.0, { pair.1 }.key), i + 1) })
    |> dict.from_list
  let selected = case selected {
    Some(b) ->
      case dict.has_key(badges, b) {
        True -> Some(b)
        False -> None
      }
    None -> None
  }
  let frame =
    render_frame(
      views,
      badges,
      selected,
      list.length(waiting),
      interval_ms,
      tui.now_hms(),
      next_feed,
      tui.size(),
      color,
    )
  case frame == last_frame {
    True -> Nil
    False -> tui.write(frame)
  }
  case views {
    [] ->
      case tui.next_key(interval_ms) {
        "q" | "esc" -> 1
        _ ->
          loop(fixed_id, interval_ms, color, next_feed, dict.new(), None, frame)
      }
    _ -> {
      let all_complete = list.all(views, model.is_complete)
      let witnessed =
        list.any(views, fn(v) {
          model.is_complete(v) && dict.get(prev, v.id) == Ok(False)
        })
      case all_complete && witnessed {
        True -> {
          tui.sleep_ms(1500)
          0
        }
        False -> {
          let next_prev =
            list.map(views, fn(v) { #(v.id, model.is_complete(v)) })
            |> dict.from_list
          case tui.next_key(interval_ms) {
            "esc" ->
              case selected {
                Some(_) ->
                  loop(
                    fixed_id,
                    interval_ms,
                    color,
                    next_feed,
                    next_prev,
                    None,
                    frame,
                  )
                None ->
                  case all_complete {
                    True -> 0
                    False -> 1
                  }
              }
            "q" ->
              case all_complete {
                True -> 0
                False -> 1
              }
            "d" -> {
              apply_mark(selected, Done)
              loop(
                fixed_id,
                interval_ms,
                color,
                next_feed,
                next_prev,
                None,
                frame,
              )
            }
            "s" -> {
              apply_mark(selected, Skipped)
              loop(
                fixed_id,
                interval_ms,
                color,
                next_feed,
                next_prev,
                None,
                frame,
              )
            }
            key -> {
              let next_sel = select_badge(key, waiting, selected)
              loop(
                fixed_id,
                interval_ms,
                color,
                next_feed,
                next_prev,
                next_sel,
                frame,
              )
            }
          }
        }
      }
    }
  }
}

fn apply_mark(selected: Option(Badge), status: Status) -> Nil {
  case selected {
    Some(#(tid, key)) -> {
      let _ = store.mark(tid, key, status, "via watch")
      Nil
    }
    None -> Nil
  }
}

fn select_badge(
  key: String,
  waiting: List(#(String, Step)),
  current: Option(Badge),
) -> Option(Badge) {
  case int.parse(key) {
    Ok(n) if n >= 1 && n <= 9 ->
      case list.drop(waiting, n - 1) |> list.first {
        Ok(#(tid, step)) -> Some(#(tid, step.key))
        Error(Nil) -> current
      }
    _ -> current
  }
}

fn load_views(fixed_id: Option(String)) -> List(View) {
  case fixed_id {
    Some(id) ->
      case store.load_view(id) {
        Some(v) -> [v]
        None -> []
      }
    None -> {
      let all =
        store.all_trains()
        |> list.filter_map(fn(id) {
          case store.load_view(id) {
            Some(v) -> Ok(v)
            None -> Error(Nil)
          }
        })
      let now = store.now_sec()
      let active =
        list.filter(all, fn(v) {
          !model.is_complete(v) && model.attended(v, now)
        })
      case active {
        [] -> list.take(all, 1)
        _ -> active
      }
    }
  }
}

fn collect_waiting(views: List(View)) -> List(#(String, Step)) {
  views
  |> list.flat_map(fn(v) {
    list.zip(v.steps, v.marks)
    |> list.filter_map(fn(pair) {
      case { pair.1 }.status {
        NeedsUser -> Ok(#(v.id, pair.0))
        _ -> Error(Nil)
      }
    })
  })
  |> list.take(9)
}

fn poll_whispers(feed: WhisperFeed) -> WhisperFeed {
  let base = envoy.get("REEDS_URL") |> result.unwrap("http://localhost:7333")
  let url =
    base
    <> "/t/"
    <> feed.prefix
    <> "?since="
    <> int.to_string(feed.cursor)
    <> "&limit=500"
  case proc.run("curl", ["-fsS", "--max-time", "2", url]) {
    #(0, body) ->
      case parse_whispers_page(body) {
        Ok(#(next_since, _more, raw_rows)) -> {
          let new_rows =
            list.map(raw_rows, fn(r) { WhisperRow(r.0, r.1, r.2, r.3) })
          let combined = list.append(feed.rows, new_rows)
          let trimmed = case list.length(combined) > 200 {
            True -> list.drop(combined, list.length(combined) - 200)
            False -> combined
          }
          WhisperFeed(
            prefix: feed.prefix,
            cursor: next_since,
            state: "live",
            rows: trimmed,
          )
        }
        Error(Nil) -> WhisperFeed(..feed, state: "err")
      }
    _ -> WhisperFeed(..feed, state: "down")
  }
}

/// Pure frame renderer for train watch (supports single pane, side-by-side split, and stacked split).
pub fn render_frame(
  views: List(View),
  badges: Dict(Badge, Int),
  selected: Option(Badge),
  waiting_count: Int,
  interval_ms: Int,
  now_hms: String,
  feed: Option(WhisperFeed),
  size: Size,
  color: ColorMode,
) -> String {
  let width = int.max(0, size.columns - 1)
  let max_rows = int.max(1, size.rows - 1)
  let rendered_lines = case feed {
    None ->
      train_pane(
        views,
        badges,
        selected,
        waiting_count,
        interval_ms,
        now_hms,
        width,
        max_rows,
      )
      |> list.take(max_rows)
      |> list.map(render_line(_, width, color))
    Some(wf) if width >= 100 -> {
      let left_w = width / 2 - 2
      let right_w = width - left_w - 3
      let left =
        train_pane(
          views,
          badges,
          selected,
          waiting_count,
          interval_ms,
          now_hms,
          left_w,
          max_rows,
        )
        |> pad_rows(max_rows)
      let right = whisper_pane(wf, right_w, max_rows) |> pad_rows(max_rows)
      let sep = render_line(plain([dim(" │ ", Muted)]), 3, color)
      list.zip(left, right)
      |> list.map(fn(pair) {
        let l_out = render_padded_col(pair.0, left_w, color)
        let r_out = render_line(pair.1, right_w, color)
        l_out <> sep <> r_out
      })
    }
    Some(wf) -> {
      let top_h = int.max(3, max_rows / 2)
      let bot_h = int.max(2, max_rows - top_h)
      let top =
        train_pane(
          views,
          badges,
          selected,
          waiting_count,
          interval_ms,
          now_hms,
          width,
          top_h,
        )
        |> pad_rows(top_h)
      let bot = whisper_pane(wf, width, bot_h) |> list.take(bot_h)
      list.append(top, bot)
      |> list.take(max_rows)
      |> list.map(render_line(_, width, color))
    }
  }
  "\u{1b}[H\u{1b}[2J" <> string.join(rendered_lines, "\r\n")
}

fn render_padded_col(line: Line, width: Int, color: ColorMode) -> String {
  let clipped = ansi.clip_spans(line.spans, width)
  let vis = list.fold(clipped, 0, fn(acc, s) { acc + display_width(s.text) })
  let pad = case vis < width {
    True -> [span(string.repeat(" ", width - vis), Default, False)]
    False -> []
  }
  render_line(Line(..line, spans: list.append(clipped, pad)), width, color)
}

fn pad_rows(lines: List(Line), height: Int) -> List(Line) {
  let taken = list.take(lines, height)
  let missing = int.max(0, height - list.length(taken))
  list.append(taken, list.repeat(plain([]), missing))
}

fn train_pane(
  views: List(View),
  badges: Dict(Badge, Int),
  selected: Option(Badge),
  waiting_count: Int,
  interval_ms: Int,
  now_hms: String,
  width: Int,
  height: Int,
) -> List(Line) {
  let refresh = format_interval(interval_ms)
  case views {
    [] -> [
      plain([
        span(" TRAIN", Foam, True),
        dim("   refresh " <> refresh <> "   " <> now_hms, Muted),
      ]),
      rule(width),
      plain([span("   no trains yet, waiting", Subtle, False)]),
      plain([dim("   q or Esc to quit", Muted)]),
    ]
    _ -> {
      let title = case list.length(views) {
        1 -> " TRAIN"
        n -> " TRAINS (" <> int.to_string(n) <> ")"
      }
      let header = [
        plain([
          span(title, Foam, True),
          dim("   refresh " <> refresh <> "   " <> now_hms, Muted),
        ]),
        rule(width),
      ]
      let sections =
        list.flat_map(views, fn(v) {
          list.append(section_lines(v, badges, selected, width), [plain([])])
        })
      let hint = case selected {
        Some(_) ->
          Some(
            plain([
              span(" d", Pine, True),
              dim(" done  ", Muted),
              span("s", Gold, True),
              dim(" skip  ", Muted),
              span("esc", Subtle, True),
              dim(" cancel", Muted),
            ]),
          )
        None if waiting_count > 0 ->
          Some(
            plain([
              span(" 1-" <> int.to_string(waiting_count), Iris, True),
              dim(" select waiting step  ", Muted),
              span("q", Subtle, True),
              dim(" quit", Muted),
            ]),
          )
        None -> None
      }
      let body = list.append(header, sections)
      case hint {
        None -> body
        Some(h) -> {
          let trimmed = list.take(body, int.max(0, height - 1))
          let pad = int.max(0, height - 1 - list.length(trimmed))
          list.flatten([trimmed, list.repeat(plain([]), pad), [h]])
        }
      }
    }
  }
}

fn section_lines(
  view: View,
  badges: Dict(Badge, Int),
  selected: Option(Badge),
  width: Int,
) -> List(Line) {
  let title = sanitize(view.title) <> " (" <> view.id <> ")"
  let dashes = string.repeat("─", int.max(0, width - display_width(title) - 6))
  let head =
    plain([
      dim(" ── ", Muted),
      span(title <> " ", Gold, True),
      dim(dashes, Muted),
    ])
  let rows = case view.steps {
    [] -> [plain([dim("   empty plan, waiting", Muted)])]
    _ ->
      list.zip(view.steps, view.marks)
      |> list.map(fn(pair) {
        step_line(view.id, pair.0, pair.1, badges, selected)
      })
  }
  let fail_count = list.count(view.marks, fn(m) { m.status == Fail })
  let wait_count = list.count(view.marks, fn(m) { m.status == NeedsUser })
  let alerts =
    list.flatten([
      case view.runner_gone {
        True -> [plain([span("   runner heartbeat lost", Love, False)])]
        False -> []
      },
      case fail_count > 0, wait_count > 0, model.is_complete(view) {
        True, _, _ -> [
          plain([
            span(
              "   train stalled: "
                <> int.to_string(fail_count)
                <> " step(s) broken",
              Love,
              True,
            ),
          ]),
        ]
        False, True, _ -> [
          plain([
            span(
              "   waiting on a human: "
                <> int.to_string(wait_count)
                <> " step(s)",
              Foam,
              True,
            ),
          ]),
        ]
        False, False, True -> [
          plain([span("   all steps done, party over", Pine, True)]),
        ]
        _, _, _ -> []
      },
    ])
  list.flatten([[head], rows, alerts])
}

fn step_line(
  tid: String,
  step: Step,
  mark: Mark,
  badges: Dict(Badge, Int),
  selected: Option(Badge),
) -> Line {
  let #(tag, tag_color, label_color, label_bold, label_dim) = case mark.status {
    Done -> #("[done]", Pine, Text, False, False)
    Live -> #("[live]", Gold, Text, True, False)
    Fail -> #("[FAIL]", Love, Text, False, False)
    NeedsUser -> #("[user]", Foam, Text, False, False)
    Skipped -> #("[skip]", Muted, Muted, False, True)
    Pending -> #("[....]", Muted, Muted, False, True)
  }
  let badge_key = #(tid, step.key)
  let is_sel = selected == Some(badge_key)
  let bg = case is_sel {
    True -> Surface
    False -> Default
  }
  let label = case dict.get(badges, badge_key) {
    Ok(n) -> "[" <> int.to_string(n) <> "] " <> sanitize(step.label)
    Error(Nil) -> sanitize(step.label)
  }
  let detail_spans = case sanitize(mark.detail) {
    "" -> []
    d -> [Span("  (" <> d <> ")", Muted, bg, False, True)]
  }
  Line(
    list.flatten([
      [
        Span(
          case is_sel {
            True -> " ▎ "
            False -> "   "
          },
          Iris,
          bg,
          True,
          False,
        ),
        Span(
          tag <> "  ",
          tag_color,
          bg,
          mark.status == Live || mark.status == Fail,
          label_dim,
        ),
        Span(label, label_color, bg, label_bold || is_sel, label_dim),
      ],
      detail_spans,
    ]),
    is_sel,
    None,
  )
}

fn whisper_pane(feed: WhisperFeed, width: Int, height: Int) -> List(Line) {
  let #(marker, color): #(String, Color) = case feed.state {
    "live" -> #("[live]", Pine)
    "down" -> #("[down]", Love)
    "err" -> #("[err] ", Gold)
    _ -> #("[....]", Muted)
  }
  let header = [
    plain([
      span(" REEDS  " <> feed.prefix <> "  ", Foam, True),
      span(marker, color, True),
    ]),
    rule(width),
  ]
  let cap = int.max(0, height - 2)
  let visible = case list.length(feed.rows) > cap {
    True -> list.drop(feed.rows, list.length(feed.rows) - cap)
    False -> feed.rows
  }
  let lines =
    list.map(visible, fn(row) {
      let stamp = format_hms_ms(row.ts_ms)
      let kind_color = case row.kind {
        "done" -> Pine
        "needs-user" -> Foam
        _ -> Muted
      }
      let short_topic = strip_topic_prefix(row.topic, feed.prefix)
      plain([
        dim(" " <> stamp <> " ", Muted),
        span(pad_right(sanitize(row.kind), 11) <> " ", kind_color, False),
        span(pad_right(sanitize(short_topic), 14) <> " ", Text, True),
        span(sanitize(row.body), Subtle, False),
      ])
    })
  list.append(header, lines)
}

fn strip_topic_prefix(topic: String, prefix: String) -> String {
  let stripped = case string.starts_with(topic, prefix) {
    True -> string.drop_start(topic, string.length(prefix))
    False -> topic
  }
  let clean = trim_leading_dots(stripped)
  case clean {
    "" -> "."
    _ -> clean
  }
}

fn trim_leading_dots(s: String) -> String {
  case string.starts_with(s, ".") {
    True -> trim_leading_dots(string.drop_start(s, 1))
    False -> s
  }
}

fn pad_right(text: String, width: Int) -> String {
  let clipped = ansi.slice_width(text, width)
  let w = display_width(clipped)
  clipped <> string.repeat(" ", int.max(0, width - w))
}

fn format_interval(ms: Int) -> String {
  case ms % 1000 {
    0 -> int.to_string(ms / 1000) <> "s"
    _ -> int.to_string(ms) <> "ms"
  }
}
