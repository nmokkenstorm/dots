import gleam/erlang/process
import gleam/option.{None, Some}
import teal_review/art.{Search, VideoId}
import teal_review/prefetch.{Summary}
import teal_review/row.{type Mix, type Row, Mix, Row}

fn make_row(
  track: String,
  origin: option.Option(String),
  group: option.Option(Mix),
) -> Row {
  Row(
    line: "{}",
    track: track,
    artists: ["Artist"],
    played_time: "2026-12-21T14:35:00Z",
    reason: "no match",
    origin: origin,
    duration: None,
    agent: "teal-now/0.2",
    group: group,
  )
}

fn drain_count(subject: process.Subject(a), acc: Int) -> Int {
  case process.receive(subject, 0) {
    Ok(_) -> drain_count(subject, acc + 1)
    Error(Nil) -> acc
  }
}

pub fn prefetch_deduplicates_and_enriches_missing_origins_test() {
  let rows = [
    make_row(
      "Track 1",
      Some("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=10"),
      Some(Mix("Mix", "https://www.youtube.com/watch?v=dQw4w9WgXcQ")),
    ),
    make_row(
      "Track 2",
      Some("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=90"),
      Some(Mix("Mix", "https://www.youtube.com/watch?v=dQw4w9WgXcQ")),
    ),
    // Empty string origin should still be enriched
    make_row("Empty Origin", Some(""), None),
    // Non-YouTube origin must NEVER be clobbered
    make_row("SoundCloud Track", Some("https://soundcloud.com/a/b"), None),
  ]

  let fetch_calls = process.new_subject()
  let attach_calls = process.new_subject()

  let fetch = fn(source) {
    process.send(fetch_calls, source)
    case source {
      VideoId(id) -> Ok(id)
      Search(_, _) -> Ok("abc123_-XYZ")
    }
  }
  let attach = fn(item: Row, url) {
    process.send(attach_calls, #(item.track, url))
    True
  }

  let summary = prefetch.run(rows, fetch, attach)
  assert summary == Summary(cached: 4, total: 4, enriched: 1)
  // 2 mix rows share 1 video ID -> only 3 distinct fetch calls total
  assert drain_count(fetch_calls, 0) == 3
  // Only "Empty Origin" was enriched; "SoundCloud Track" was untouched
  assert process.receive(attach_calls, 0)
    == Ok(#("Empty Origin", "https://www.youtube.com/watch?v=abc123_-XYZ"))
  assert process.receive(attach_calls, 0) == Error(Nil)
}
