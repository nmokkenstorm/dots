import dots/ansi.{NoColor, TrueColor}
import dots/tui.{Size}
import gleam/dict
import gleam/option.{None, Some}
import gleam/string
import train
import train/model.{Done, Fail, Live, Mark, NeedsUser, Step, View}
import train/watch

pub fn parse_plan_and_state_test() {
  let plan = "# comment\na|first step|echo ok\nb|second|exit 75\n"
  let assert Ok(steps) = model.parse_plan(plan, "test")
  assert steps
    == [Step("a", "first step", "echo ok"), Step("b", "second", "exit 75")]

  let state = "a|done|\nb|needs-user|waiting on review\n"
  let assert Ok(entries) = model.parse_state(state, "test")
  assert model.format_summary("rel", steps, entries) == "rel 1/2 [user] second"
  assert model.render_state(entries) == state
}

pub fn valid_id_and_clean_test() {
  assert model.valid_id("release-1")
  assert !model.valid_id("Release_1")
  assert !model.valid_id("-bad")
  assert model.clean("a | b\nc\td", 20) == "a   b c d"
}

pub fn watch_renders_sections_and_split_whispers_test() {
  let view =
    View(
      id: "demo",
      title: "Release Demo",
      steps: [Step("a", "merge pr", "true"), Step("b", "tag", "exit 75")],
      marks: [Mark(Done, ""), Mark(NeedsUser, "needs approval")],
      runner_gone: False,
      dir_mtime: 1000,
      heartbeat_age: Some(5),
    )
  let badges = dict.from_list([#(#("demo", "b"), 1)])
  let frame =
    watch.render_frame(
      [view],
      badges,
      Some(#("demo", "b")),
      1,
      2000,
      "12:00:00",
      None,
      Size(80, 20),
      TrueColor,
    )
  assert string.contains(frame, "Release Demo (demo)")
  assert string.contains(frame, "[done]")
  assert string.contains(frame, "[user]")
  assert string.contains(frame, "[1] tag")
  assert string.contains(frame, "waiting on a human: 1 step(s)")

  let plain_idle =
    watch.render_frame(
      [],
      dict.new(),
      None,
      0,
      2000,
      "12:00:00",
      None,
      Size(80, 20),
      NoColor,
    )
  assert string.contains(plain_idle, "no trains yet, waiting")
  assert !string.contains(plain_idle, "38;2;")

  // Side-by-side whisper split preserves selected Surface highlight and renders whispers
  let feed =
    watch.WhisperFeed(prefix: "train", cursor: 2, state: "live", rows: [
      watch.WhisperRow(
        1_700_000_000_000,
        "done",
        "train.demo.a",
        "{\"ok\":true}",
      ),
    ])
  let split_frame =
    watch.render_frame(
      [view],
      badges,
      Some(#("demo", "b")),
      1,
      2000,
      "12:00:00",
      Some(feed),
      Size(120, 20),
      TrueColor,
    )
  assert string.contains(split_frame, "REEDS  train")
  assert string.contains(split_frame, "demo.a")
  assert string.contains(split_frame, "48;2;38;35;58m")
}

pub fn attended_and_complete_test() {
  let done_view =
    View("t", "T", [Step("a", "A", "true")], [Mark(Done, "")], False, 0, None)
  assert model.is_complete(done_view)

  let stale_live =
    View(
      "t",
      "T",
      [Step("a", "A", "true")],
      [Mark(Live, "")],
      True,
      0,
      Some(90),
    )
  assert !model.attended(stale_live, 20_000)

  let fresh_hb =
    View(
      "t",
      "T",
      [Step("a", "A", "true")],
      [Mark(Fail, "")],
      False,
      0,
      Some(10),
    )
  assert model.attended(fresh_hb, 20_000)
}

pub fn parse_watch_flags_rejects_bad_flags_test() {
  assert train.parse_watch_flags(["--bogus"], None, 2000, None)
    == Error("unknown flag: --bogus")
  assert train.parse_watch_flags(["--interval"], None, 2000, None)
    == Error("--interval requires a numeric value")
  assert train.parse_watch_flags(["--interval", "abc"], None, 2000, None)
    == Error("invalid --interval value: abc")
  assert train.parse_watch_flags(["demo", "--whispers"], None, 2000, None)
    == Ok(#(Some("demo"), 2000, Some("train")))
}
