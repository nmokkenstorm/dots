import gleam/list
import gleam/string
import teal_review/fixtures
import teal_review/queue
import teal_review/render
import teal_review/term.{Size}

pub fn lines_test() {
  let clock = fn(_) { "15:35" }
  let texts =
    render.lines(queue.items(fixtures.sample_queue()), 2, clock)
    |> list.map(fn(l) { l.0 })
  let assert [title, ..] = texts
  assert string.starts_with(title, "TEAL REVIEW  4 held")
  assert list.any(texts, string.starts_with(
    _,
    "  -- Liquicity x Chillhop (mix, 2 tracks)",
  ))
  assert list.contains(texts, "> [hold] 15:35  Wherever You Are  ·  Desh")
  assert list.contains(
    texts,
    "  [hold] 15:35  Tomorrowland 2026  ·  Andromedik",
  )
  assert list.contains(texts, "no match · 2:05 · teal-now/0.2")
}

pub fn empty_queue_test() {
  let texts = render.lines([], 0, fn(_) { "" }) |> list.map(fn(l) { l.0 })
  assert list.contains(texts, "nothing held, all clear")
}

pub fn frame_clips_to_terminal_size_test() {
  let rendered =
    render.frame(
      queue.items(fixtures.sample_queue()),
      0,
      "approved",
      Size(columns: 12, rows: 3),
      fn(_) { "15:35" },
    )
  assert string.starts_with(rendered, "\u{1b}[H\u{1b}[2J")
  let rows =
    rendered
    |> string.drop_start(7)
    |> string.split("\r\n")
  assert list.length(rows) == 2
  assert list.first(rows) == Ok("\u{1b}[1mTEAL REVIEW\u{1b}[0m")
}
