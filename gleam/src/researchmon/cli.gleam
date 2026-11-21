//// Command-line arguments, parsed once into a command.

import gleam/result
import researchmon/thread_id.{type ThreadId}

pub type Command {
  Status
  Track(ThreadId)
  Untrack(ThreadId)
  List
  Sample
  Daemon
}

pub const usage =
  "usage: researchmon [status | track [id] | untrack [id] | list | sample | --on]
track and untrack fall back to CODEX_THREAD_ID; the id must be a Codex thread UUID"

/// `env_thread` is CODEX_THREAD_ID, the thread a Codex session runs in.
pub fn parse(
  args: List(String),
  env_thread: Result(String, Nil),
) -> Result(Command, String) {
  case args {
    [] | ["status"] -> Ok(Status)
    ["list"] -> Ok(List)
    ["sample"] -> Ok(Sample)
    ["--daemon"] -> Ok(Daemon)
    ["track"] -> thread(env_thread) |> result.map(Track)
    ["track", id] -> thread(Ok(id)) |> result.map(Track)
    ["untrack"] -> thread(env_thread) |> result.map(Untrack)
    ["untrack", id] -> thread(Ok(id)) |> result.map(Untrack)
    _ -> Error(usage)
  }
}

fn thread(raw: Result(String, Nil)) -> Result(ThreadId, String) {
  raw |> result.try(thread_id.parse) |> result.replace_error(usage)
}
