import gleam/list
import gleam/option.{None, Some}
import teal_review/fixtures
import teal_review/row

pub fn parse_queue_skips_broken_lines_test() {
  let rows =
    row.parse_queue(
      fixtures.line("A", "B", "")
      <> "\n{\"half\n\n"
      <> fixtures.line("C", "D", ""),
    )
  assert list.map(rows, fn(r) { r.track }) == ["A", "C"]
  let assert [first, ..] = rows
  assert first.artists == ["B"]
  assert first.duration == Some(125)
  assert first.group == None
}
