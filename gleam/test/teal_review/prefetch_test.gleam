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

pub fn prefetch_deduplicates_and_enriches_missing_origins_test() {
  let rows = [
    // Two mix tracks sharing the same YouTube video ID (already has origin)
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
    // Lone play without origin (needs search + attach_origin)
    make_row("Lone Track", None, None),
  ]

  let fetch = fn(source) {
    case source {
      VideoId(id) -> Ok(id)
      Search(_, _) -> Ok("abc123_-XYZ")
    }
  }
  let attach = fn(_row, url) {
    url == "https://www.youtube.com/watch?v=abc123_-XYZ"
  }

  let summary = prefetch.run(rows, fetch, attach)
  assert summary == Summary(cached: 3, total: 3, enriched: 1)
  assert prefetch.format_summary(summary)
    == "prefetched 3/3 thumbnails, enriched 1 urls"
}
