import gleam/list
import gleam/option.{None, Some}
import teal_review/input.{
  Approve, Decide, Down, Escape, Open, Other, Press, Quit, Reject, Up,
}

pub fn on_key_test() {
  let cases = [
    #(0, Press("j"), 1, None),
    #(0, Down, 1, None),
    #(4, Press("j"), 4, None),
    #(2, Press("k"), 1, None),
    #(0, Up, 0, None),
    #(1, Press("a"), 1, Some(Decide(Approve(remember: False)))),
    #(1, Press("A"), 1, Some(Decide(Approve(remember: True)))),
    #(1, Press("r"), 1, Some(Decide(Reject(remember: False)))),
    #(1, Press("R"), 1, Some(Decide(Reject(remember: True)))),
    #(1, Press("o"), 1, Some(Open)),
    #(1, Press("q"), 1, Some(Quit)),
    #(1, Escape, 1, Some(Quit)),
    #(1, Press("x"), 1, None),
    #(1, Other, 1, None),
  ]
  list.each(cases, fn(case_) {
    let #(cursor, key, moved, command) = case_
    assert input.on_key(cursor, key, 5) == #(moved, command)
  })
}

pub fn clamp_test() {
  let cases = [#(7, 3, 2), #(0, 0, 0), #(-1, 3, 0)]
  list.each(cases, fn(case_) {
    assert input.clamp(case_.0, case_.1) == case_.2
  })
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
    assert input.key_of(case_.0) == case_.1
  })
}
