import gleam/string
import teal_review/row.{type Row}

pub fn line(track: String, artist: String, mix: String) -> String {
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

pub fn sample_queue() -> List(Row) {
  [
    line("Tomorrowland 2026", "Andromedik", ""),
    line("Wherever You Are", "Desh", "Liquicity x Chillhop"),
    line("Hoenn Routes", "kylekrempy", ""),
    line("Bloom", "Sweeps", "Liquicity x Chillhop"),
  ]
  |> string.join("\n")
  |> row.parse_queue
}
