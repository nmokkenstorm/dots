import gleam/list
import gleam/option.{None, Some}
import gleam/string
import teal_review/art.{HalfBlock, HalfBlockArt, Kitty, KittyArt, NoArt}
import teal_review/fixtures
import teal_review/queue
import teal_review/render
import teal_review/term.{NoColor, Size, TrueColor}
import teal_review/time.{type LocalTime, LocalTime}

fn now_sample() -> LocalTime {
  // 2026-11-21 15:50 local (15 minutes after fixture playedTime 15:35)
  LocalTime(
    epoch: 1_795_276_200,
    year: 2026,
    month: 11,
    day: 21,
    hour: 15,
    minute: 50,
    weekday: 6,
  )
}

fn played_same_day() -> LocalTime {
  LocalTime(
    epoch: 1_795_275_300,
    year: 2026,
    month: 11,
    day: 21,
    hour: 15,
    minute: 35,
    weekday: 6,
  )
}

pub fn plain_lines_shows_header_rows_reason_and_inspector_test() {
  let texts =
    render.plain_lines(
      queue.items(fixtures.sample_queue()),
      2,
      "approved: 1 track",
      Size(columns: 90, rows: 20),
      now_sample(),
      fn(_) { Some(played_same_day()) },
    )
  let assert [title, ..] = texts
  assert string.contains(title, "TEAL REVIEW")
  assert string.contains(title, "4 held")
  assert string.contains(title, "3/5")
  assert list.any(texts, string.contains(
    _,
    "-- Liquicity x Chillhop · 2 tracks",
  ))
  assert list.any(texts, fn(line) {
    string.starts_with(line, " ▎ 15:35   Wherever You Are · Desh")
    && string.contains(line, "no match")
  })
  assert list.any(texts, string.contains(_, "Held:   no match"))
  assert list.any(texts, string.contains(
    _,
    "Played: Sat Nov 21, 15:35 (15m ago)",
  ))
  assert list.any(texts, string.contains(
    _,
    "https://www.youtube.com/watch?v=x&t=84",
  ))
  assert list.any(texts, string.contains(_, "approved: 1 track"))
}

pub fn mix_header_inspector_test() {
  let texts =
    render.plain_lines(
      queue.items(fixtures.sample_queue()),
      1,
      "",
      Size(columns: 90, rows: 20),
      now_sample(),
      fn(_) { Some(played_same_day()) },
    )
  assert list.any(texts, string.contains(_, "Liquicity x Chillhop"))
  assert list.any(texts, string.contains(_, "2 tracks held"))
  assert list.any(texts, string.contains(_, "a/A approves all, r/R rejects all"))
}

pub fn empty_queue_test() {
  let texts =
    render.plain_lines(
      [],
      0,
      "",
      Size(columns: 80, rows: 20),
      now_sample(),
      fn(_) { option.None },
    )
  assert list.any(texts, string.contains(_, "all clear"))
  assert list.any(texts, string.contains(_, "nothing held, all clear"))
}

pub fn frame_clips_to_terminal_size_test() {
  let rendered =
    render.frame(
      queue.items(fixtures.sample_queue()),
      0,
      "approved",
      Size(columns: 12, rows: 3),
      now_sample(),
      fn(_) { Some(played_same_day()) },
      NoColor,
      NoArt,
      None,
    )
  assert string.starts_with(rendered, "\u{1b}[H\u{1b}[2J")
  let rows =
    rendered
    |> string.drop_start(7)
    |> string.split("\r\n")
  assert list.length(rows) == 2
  assert list.first(rows) == Ok("\u{1b}[1m TEAL REVIE\u{1b}[0m")
}

pub fn truecolor_vs_nocolor_test() {
  let items = queue.items(fixtures.sample_queue())
  let size = Size(columns: 80, rows: 20)
  let color_frame =
    render.frame(
      items,
      0,
      "",
      size,
      now_sample(),
      fn(_) { Some(played_same_day()) },
      TrueColor,
      HalfBlock,
      None,
    )
  let plain_frame =
    render.frame(
      items,
      0,
      "",
      size,
      now_sample(),
      fn(_) { Some(played_same_day()) },
      NoColor,
      NoArt,
      None,
    )
  assert string.contains(color_frame, "\u{1b}[38;2;")
  assert string.contains(color_frame, "\u{1b}[48;2;38;35;58m")
  assert !string.contains(plain_frame, "38;2;")
  assert !string.contains(plain_frame, "48;2;")
  assert string.contains(plain_frame, "\u{1b}[7m")
}

pub fn renders_halfblock_and_kitty_art_test() {
  let items = queue.items(fixtures.sample_queue())
  let size = Size(columns: 80, rows: 20)
  let block = HalfBlockArt(["ART1", "ART2", "ART3", "ART4", "ART5"])
  let hb_frame =
    render.frame(
      items,
      0,
      "",
      size,
      now_sample(),
      fn(_) { Some(played_same_day()) },
      TrueColor,
      HalfBlock,
      Some(block),
    )
  assert string.contains(hb_frame, "  ART1  ")
  assert string.contains(hb_frame, "  ART5  ")

  let kitty_frame =
    render.frame(
      items,
      0,
      "",
      size,
      now_sample(),
      fn(_) { Some(played_same_day()) },
      TrueColor,
      Kitty(False),
      Some(KittyArt("AAAA", False)),
    )
  assert string.contains(kitty_frame, "\u{1b}_Ga=d,d=A,q=2\u{1b}\\")
  assert string.contains(kitty_frame, "\u{1b}_Ga=T,f=100,q=2,c=20,r=5,m=0;AAAA")

  // Moving to an item with no art in Kitty mode still clears stale placements
  let kitty_empty_art =
    render.frame(
      items,
      0,
      "",
      size,
      now_sample(),
      fn(_) { Some(played_same_day()) },
      TrueColor,
      Kitty(False),
      None,
    )
  assert string.contains(kitty_empty_art, "\u{1b}_Ga=d,d=A,q=2\u{1b}\\")
  assert !string.contains(kitty_empty_art, "a=T")
}

pub fn sanitize_and_display_width_test() {
  assert render.sanitize("Hello\u{1b}[31m\nWorld\t!") == "Hello[31m World !"
  assert render.display_width("abc") == 3
  assert render.display_width("日本語") == 6
  assert render.display_width("a日b") == 4
}

pub fn compact_reason_test() {
  assert render.compact_reason("no confident MusicBrainz match")
    == "no MB match"
  assert render.compact_reason("title reads as non-music and nothing matched")
    == "non-music"
  assert render.compact_reason("short reason") == "short reason"
}

pub fn scroll_offset_test() {
  assert render.scroll_offset(0, 20, 5) == 0
  assert render.scroll_offset(10, 20, 5) == 8
  assert render.scroll_offset(19, 20, 5) == 15
  assert render.scroll_offset(2, 4, 10) == 0
}
