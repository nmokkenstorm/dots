//// Preemptive thumbnail caching and YouTube originUri enrichment for held plays.

import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import teal_review/art.{type ThumbSource, Search, VideoId}
import teal_review/row.{type Row}

pub type Summary {
  Summary(cached: Int, total: Int, enriched: Int)
}

/// Resolve missing YouTube URLs and cache thumbnails for `rows`, deduplicating repeated video IDs/queries.
pub fn run(
  rows: List(Row),
  fetch: fn(ThumbSource) -> Result(String, Nil),
  attach: fn(Row, String) -> Bool,
) -> Summary {
  let #(cached, enriched, _seen) =
    list.fold(rows, #(0, 0, dict.new()), fn(acc, row) {
      let #(c, e, seen) = acc
      case source_of(row) {
        None -> #(c, e, seen)
        Some(#(source, has_origin)) -> {
          let key = source_key(source)
          let #(result, next_seen) = case dict.get(seen, key) {
            Ok(prev) -> #(prev, seen)
            Error(Nil) -> {
              let res = fetch(source)
              #(res, dict.insert(seen, key, res))
            }
          }
          case result {
            Error(Nil) -> #(c, e, next_seen)
            Ok(video_id) -> {
              let added_origin = case has_origin {
                True -> 0
                False ->
                  case
                    attach(row, "https://www.youtube.com/watch?v=" <> video_id)
                  {
                    True -> 1
                    False -> 0
                  }
              }
              #(c + 1, e + added_origin, next_seen)
            }
          }
        }
      }
    })
  Summary(cached: cached, total: list.length(rows), enriched: enriched)
}

pub fn format_summary(summary: Summary) -> String {
  "prefetched "
  <> int.to_string(summary.cached)
  <> "/"
  <> int.to_string(summary.total)
  <> " thumbnails, enriched "
  <> int.to_string(summary.enriched)
  <> " urls"
}

fn has_non_empty_origin(row: Row) -> Bool {
  case row.origin {
    Some(url) -> string.trim(url) != ""
    None -> False
  }
}

fn source_of(row: Row) -> Option(#(ThumbSource, Bool)) {
  let has_origin = has_non_empty_origin(row)
  let existing = case row.origin {
    Some(url) if url != "" -> Some(url)
    _ ->
      case row.group {
        Some(mix) if mix.url != "" -> Some(mix.url)
        _ -> None
      }
  }
  case existing |> option.then(art.youtube_id) {
    Some(id) -> Some(#(VideoId(id), has_origin))
    None -> {
      let query = string.trim(row.track <> " " <> string.join(row.artists, " "))
      case query {
        "" -> None
        q -> Some(#(Search(art.query_key(q), q), has_origin))
      }
    }
  }
}

fn source_key(source: ThumbSource) -> String {
  case source {
    VideoId(id) -> "v:" <> id
    Search(key, _) -> "q:" <> key
  }
}
