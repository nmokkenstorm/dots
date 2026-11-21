import gleam/list
import gleam/option.{None, Some}
import gleam/string
import teal_review/row.{type Row}
import teal_review/view.{
  Approve, Down, Escape, Open, Other, Press, Quit, Reject, Up,
}

fn line(track: String, artist: String, mix: String) -> String {
  let group = case mix {
    "" -> ""
    title ->
      ",\"group\":{\"title\":\""
      <> title
      <> "\",\"url\":\"https://www.youtube.com/watch?v=x\"}"
  }
  "{\"record\":{\"trackName\":\""
  <> track
  <> "\",\"artists\":[{\"artistName\":\""
  <> artist
  <> "\"}],\"playedTime\":\"2026-11-21T14:35:16.955Z\",\"duration\":125,\"originUri\":\"https://www.youtube.com/watch?v=x&t=84\",\"submissionClientAgent\":\"teal-now/0.2 (macos)\"},\"reason\":\"no match\",\"at\":\"2026-11-21T14:35:16.955Z\""
  <> group
  <> "}"
}

fn queue() -> List(Row) {
  [
    line("Tomorrowland 2026", "Andromedik", ""),
    line("Wherever You Are", "Desh", "Liquicity x Chillhop"),
    line("Hoenn Routes", "kylekrempy", ""),
    line("Bloom", "Sweeps", "Liquicity x Chillhop"),
  ]
  |> string.join("\n")
  |> row.parse_queue
}

pub fn parse_queue_skips_broken_lines_test() {
  let rows =
    row.parse_queue(line("A", "B", "") <> "\n{\"half\n\n" <> line("C", "D", ""))
  assert list.map(rows, fn(r) { r.track }) == ["A", "C"]
  let assert [first, ..] = rows
  assert first.artists == ["B"]
  assert first.duration == Some(125)
  assert first.group == None
}

pub fn mix_rows_gather_under_one_header_test() {
  let shape =
    view.items(queue())
    |> list.map(fn(item) {
      #(item.group.title, option.map(item.row, fn(r: Row) { r.track }))
    })
  assert shape
    == [
      #(None, Some("Tomorrowland 2026")),
      #(Some("Liquicity x Chillhop"), None),
      #(Some("Liquicity x Chillhop"), Some("Wherever You Are")),
      #(Some("Liquicity x Chillhop"), Some("Bloom")),
      #(None, Some("Hoenn Routes")),
    ]
}

pub fn targets_test() {
  let assert [_, header, desh, ..] = view.items(queue())
  assert list.map(view.targets(header), fn(r) { r.track })
    == ["Wherever You Are", "Bloom"]
  assert list.map(view.targets(desh), fn(r) { r.track }) == ["Wherever You Are"]
}

pub fn keys_test() {
  let cases = [
    #(0, Press("j"), 1, None),
    #(0, Down, 1, None),
    #(4, Press("j"), 4, None),
    #(2, Press("k"), 1, None),
    #(0, Up, 0, None),
    #(1, Press("a"), 1, Some(Approve(remember: False))),
    #(1, Press("A"), 1, Some(Approve(remember: True))),
    #(1, Press("r"), 1, Some(Reject(remember: False))),
    #(1, Press("R"), 1, Some(Reject(remember: True))),
    #(1, Press("o"), 1, Some(Open)),
    #(1, Press("q"), 1, Some(Quit)),
    #(1, Escape, 1, Some(Quit)),
    #(1, Press("x"), 1, None),
    #(1, Other, 1, None),
  ]
  list.each(cases, fn(case_) {
    let #(cursor, key, moved, command) = case_
    assert view.on_key(cursor, key, 5) == #(moved, command)
  })
}

pub fn clamp_test() {
  assert view.clamp(7, 3) == 2
  assert view.clamp(0, 0) == 0
  assert view.clamp(-1, 3) == 0
}

pub fn key_of_test() {
  let cases = [
    #("up", Up),
    #("down", Down),
    #("esc", Escape),
    #("a", Press("a")),
    #("", Other),
  ]
  list.each(cases, fn(case_) {
    assert view.key_of(case_.0) == case_.1
  })
}

pub fn url_of_test() {
  let assert [lone, header, segment, ..] = view.items(queue())
  assert view.url_of(header) == Some("https://www.youtube.com/watch?v=x")
  assert view.url_of(segment) == Some("https://www.youtube.com/watch?v=x&t=84")
  assert view.url_of(lone) == Some("https://www.youtube.com/watch?v=x&t=84")
}

pub fn lines_test() {
  let clock = fn(_) { "15:35" }
  let texts =
    view.lines(view.items(queue()), 2, clock) |> list.map(fn(l) { l.0 })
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
  let texts = view.lines([], 0, fn(_) { "" }) |> list.map(fn(l) { l.0 })
  assert list.contains(texts, "nothing held, all clear")
}
