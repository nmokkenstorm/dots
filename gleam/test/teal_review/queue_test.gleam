import gleam/list
import gleam/option.{None, Some}
import teal_review/fixtures
import teal_review/queue.{MixHeader, Play}
import teal_review/row.{Mix}

pub fn mix_rows_gather_under_one_header_test() {
  let shape =
    queue.items(fixtures.sample_queue())
    |> list.map(fn(item) {
      case item {
        MixHeader(mix, rows) -> #(Some(mix.title), list.length(rows), None)
        Play(r) -> #(None, 1, Some(r.track))
      }
    })
  assert shape
    == [
      #(None, 1, Some("Tomorrowland 2026")),
      #(Some("Liquicity x Chillhop"), 2, None),
      #(None, 1, Some("Wherever You Are")),
      #(None, 1, Some("Bloom")),
      #(None, 1, Some("Hoenn Routes")),
    ]
}

pub fn targets_test() {
  let assert [_, header, desh, ..] = queue.items(fixtures.sample_queue())
  assert list.map(queue.targets(header), fn(r) { r.track })
    == ["Wherever You Are", "Bloom"]
  assert list.map(queue.targets(desh), fn(r) { r.track })
    == ["Wherever You Are"]
}

pub fn url_of_test() {
  let assert [lone, header, segment, ..] = queue.items(fixtures.sample_queue())
  let empty_mix = MixHeader(Mix("Untitled", ""), [])
  let cases = [
    #(header, Some("https://www.youtube.com/watch?v=x")),
    #(segment, Some("https://www.youtube.com/watch?v=x&t=84")),
    #(lone, Some("https://www.youtube.com/watch?v=x&t=84")),
    #(empty_mix, None),
  ]
  list.each(cases, fn(case_) {
    assert queue.url_of(case_.0) == case_.1
  })
}

pub fn held_count_and_selected_test() {
  let all = queue.items(fixtures.sample_queue())
  assert queue.held_count(all) == 4
  assert queue.selected(all, 99) == None
  let assert Some(MixHeader(mix, _)) = queue.selected(all, 1)
  assert mix.title == "Liquicity x Chillhop"
}

pub fn empty_url_mixes_do_not_merge_test() {
  let r1 =
    row.Row("{}", "A", [], "", "", None, None, "", Some(Mix("Mix One", "")))
  let r2 =
    row.Row("{}", "B", [], "", "", None, None, "", Some(Mix("Mix Two", "")))
  assert list.length(queue.groups([r1, r2])) == 2
}
