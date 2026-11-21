import gleam/list
import gleam/result
import researchmon/cli.{Daemon, List, Sample, Status, Track, Untrack}
import researchmon/thread_id

const id = "0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"

pub fn parse_test() {
  let assert Ok(thread) = thread_id.parse(id)
  let cases = [
    #([], Error(Nil), Ok(Status)),
    #(["status"], Error(Nil), Ok(Status)),
    #(["list"], Error(Nil), Ok(List)),
    #(["sample"], Error(Nil), Ok(Sample)),
    #(["--daemon"], Error(Nil), Ok(Daemon)),
    #(["track", id], Error(Nil), Ok(Track(thread))),
    #(["untrack", id], Error(Nil), Ok(Untrack(thread))),
    #(["track"], Ok(id), Ok(Track(thread))),
  ]
  list.each(cases, fn(case_) {
    let #(args, env, expected) = case_
    assert cli.parse(args, env) == expected
  })
}

pub fn parse_errors_test() {
  let cases = [
    #(["track"], Error(Nil)),
    #(["track", "nope"], Error(Nil)),
    #(["bogus"], Error(Nil)),
  ]
  list.each(cases, fn(case_) {
    let #(args, env) = case_
    assert result.is_error(cli.parse(args, env))
  })
}
