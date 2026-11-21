//// One held play from teal-now's review.jsonl, keeping its original line so decisions name it exactly.

import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None}
import gleam/string

pub type Mix {
  Mix(title: String, url: String)
}

pub type Row {
  Row(
    line: String,
    track: String,
    artists: List(String),
    played_time: String,
    reason: String,
    origin: Option(String),
    duration: Option(Int),
    agent: String,
    group: Option(Mix),
  )
}

fn decoder(line: String) -> decode.Decoder(Row) {
  use track <- decode.subfield(["record", "trackName"], decode.string)
  use artists <- decode.then(decode.optionally_at(
    ["record", "artists"],
    [],
    decode.list(artist_name()),
  ))
  use played <- decode.then(decode.optionally_at(
    ["record", "playedTime"],
    "",
    decode.string,
  ))
  use origin <- decode.then(decode.optionally_at(
    ["record", "originUri"],
    None,
    decode.optional(decode.string),
  ))
  use duration <- decode.then(decode.optionally_at(
    ["record", "duration"],
    None,
    decode.optional(decode.int),
  ))
  use agent <- decode.then(decode.optionally_at(
    ["record", "submissionClientAgent"],
    "",
    decode.string,
  ))
  use reason <- decode.optional_field("reason", "", decode.string)
  use group <- decode.optional_field("group", None, decode.optional(mix()))
  decode.success(Row(
    line,
    track,
    artists,
    played,
    reason,
    origin,
    duration,
    agent,
    group,
  ))
}

fn artist_name() -> decode.Decoder(String) {
  decode.optionally_at(["artistName"], "", decode.string)
}

fn mix() -> decode.Decoder(Mix) {
  use title <- decode.optional_field("title", "", decode.string)
  use url <- decode.optional_field("url", "", decode.string)
  decode.success(Mix(title, url))
}

/// A line the daemon is still writing, or any other line that does not parse, is left for the next read.
pub fn parse_queue(text: String) -> List(Row) {
  text
  |> string.split("\n")
  |> list.filter(fn(line) { string.trim(line) != "" })
  |> list.filter_map(fn(line) { json.parse(line, decoder(line)) })
}
