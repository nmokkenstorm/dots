//// The tracked-thread list and the cached bar line, under ~/.local/state/researchmon.

import envoy
import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import researchmon/status
import researchmon/thread_id.{type ThreadId}
import simplifile

const stale_after = 20

pub fn home() -> String {
  envoy.get("RESEARCHMON_HOME")
  |> result.lazy_unwrap(fn() {
    { envoy.get("HOME") |> result.unwrap("") } <> "/.local/state/researchmon"
  })
}

pub fn tracked(home: String) -> List(String) {
  simplifile.read_directory(home <> "/threads")
  |> result.unwrap([])
  |> list.filter(fn(name) {
    simplifile.is_file(home <> "/threads/" <> name) == Ok(True)
  })
  |> list.sort(string.compare)
}

pub fn track(home: String, id: ThreadId) -> Result(Nil, simplifile.FileError) {
  use _ <- result.try(simplifile.create_directory_all(home <> "/threads"))
  simplifile.write(home <> "/threads/" <> thread_id.to_string(id), "")
}

pub fn untrack(
  home: String,
  id: ThreadId,
) -> Result(Nil, simplifile.FileError) {
  case simplifile.delete(home <> "/threads/" <> thread_id.to_string(id)) {
    Error(simplifile.Enoent) -> Ok(Nil)
    other -> other
  }
}

/// Written aside and renamed into place, so a reader never sees half a line.
pub fn publish(
  home: String,
  line: String,
) -> Result(Nil, simplifile.FileError) {
  use _ <- result.try(simplifile.create_directory_all(home))
  use _ <- result.try(simplifile.write(home <> "/status.new", line <> "\n"))
  simplifile.rename(home <> "/status.new", home <> "/status")
}

/// A line older than a few sampling rounds means the daemon is gone, whatever it last said.
pub fn fresh(mtime: Int, now: Int) -> Bool {
  now - mtime <= stale_after
}

pub fn cached(home: String, now: Int) -> String {
  let path = home <> "/status"
  {
    use info <- result.try(
      simplifile.file_info(path) |> result.replace_error(Nil),
    )
    use <- bool.guard(!fresh(info.mtime_seconds, now), Error(Nil))
    simplifile.read(path)
    |> result.map(string.trim)
    |> result.replace_error(Nil)
  }
  |> result.unwrap(status.disconnected)
}
