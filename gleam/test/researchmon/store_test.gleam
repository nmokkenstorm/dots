import gleam/list
import researchmon/status
import researchmon/store
import researchmon/thread_id
import simplifile

pub fn fresh_test() {
  let cases = [
    #(100, 100, True),
    #(100, 120, True),
    #(100, 121, False),
    #(100, 90, True),
  ]
  list.each(cases, fn(case_) {
    let #(mtime, now, expected) = case_
    assert store.fresh(mtime, now) == expected
  })
}

pub fn track_list_untrack_and_cache_test() {
  let home = "build/test-store"
  let _ = simplifile.delete(home)
  let assert Ok(first) = thread_id.parse("0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b")
  let assert Ok(second) =
    thread_id.parse("0099a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b")
  assert store.tracked(home) == []
  assert store.cached(home, 0) == status.disconnected
  let assert Ok(Nil) = store.track(home, first)
  let assert Ok(Nil) = store.track(home, second)
  assert store.tracked(home)
    == [thread_id.to_string(second), thread_id.to_string(first)]
  let assert Ok(Nil) = store.untrack(home, second)
  let assert Ok(Nil) = store.untrack(home, second)
  assert store.tracked(home) == [thread_id.to_string(first)]
  let assert Ok(Nil) = store.publish(home, "Research: 2 running")
  let assert Ok(info) = simplifile.file_info(home <> "/status")
  assert store.cached(home, info.mtime_seconds) == "Research: 2 running"
  assert store.cached(home, info.mtime_seconds + 60) == status.disconnected
}
