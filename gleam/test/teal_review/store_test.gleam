import gleam/option.{None}
import gleam/string
import teal_review/row.{type Row, Row}
import teal_review/store.{Decision}

fn make_row(track: String, artist: String) -> Row {
  Row(
    line: "{\"record\":{\"trackName\":\"" <> track <> "\"}}",
    track: track,
    artists: [artist],
    played_time: "2026-11-21T14:35:16.955Z",
    reason: "no match",
    origin: None,
    duration: None,
    agent: "teal-now/0.2",
    group: None,
  )
}

pub fn decide_cases_and_dedup_test() {
  let desh = make_row("Wherever You Are", "Desh")
  let sweeps = make_row("Bloom", "Sweeps")

  assert store.decide([desh, sweeps], True, False)
    == Decision(publish: [desh, sweeps], drop: [], allow: [], deny: [])
  assert store.decide([desh, sweeps], True, True)
    == Decision(
      publish: [desh, sweeps],
      drop: [],
      allow: ["Desh", "Sweeps"],
      deny: [],
    )
  assert store.decide([desh, sweeps], False, False)
    == Decision(publish: [], drop: [desh, sweeps], allow: [], deny: [])
  assert store.decide([desh, sweeps], False, True)
    == Decision(publish: [], drop: [desh, sweeps], allow: [], deny: [
      "Desh",
      "Sweeps",
    ])
  assert store.decide([desh, desh], True, True).allow == ["Desh"]
}

pub fn open_command_expands_home_and_placeholder_test() {
  assert store.open_command(
      ["firefox", "--new-tab", "{url}"],
      "https://x",
      "/u",
    )
    == ["firefox", "--new-tab", "https://x"]
  assert store.open_command(["~/bin/b", "{url}"], "u", "/Users/niels")
    == ["/Users/niels/bin/b", "u"]
}

pub fn parse_open_command_from_toml_test() {
  let toml =
    "[tracklist]\nenabled = true\n\n[review]\nopen_command = [\"/App/FF\", \"--new-tab\", \"{url}\"]\n"
  assert store.parse_open_command(toml) == ["/App/FF", "--new-tab", "{url}"]
  assert store.parse_open_command("[review]\nopen_command = [\"missing\"]\n")
    == ["open", "{url}"]
  assert store.parse_open_command("") == ["open", "{url}"]
}

pub fn carry_out_keeps_failed_publishes_and_removes_succeeded_test() {
  let dir = "/tmp/teal-review-store-test"
  let desh = make_row("Wherever You Are", "Desh")
  let sweeps = make_row("Bloom", "Sweeps")
  let plan = store.decide([desh, sweeps], True, True)
  let outcome =
    store.carry_out(
      dir,
      plan,
      fn(r) {
        case r.track != "Bloom" {
          True -> Ok(Nil)
          False -> Error("pds rejected")
        }
      },
      fn(_, _) { Nil },
    )
  assert outcome == "approved 1, 1 failed to publish (pds rejected)"
  assert string.contains(
    store.carry_out(
      dir,
      store.decide([desh], False, False),
      fn(_) { Ok(Nil) },
      fn(_, _) { Nil },
    ),
    "rejected 1",
  )
}
