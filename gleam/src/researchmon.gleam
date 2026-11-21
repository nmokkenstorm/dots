//// Tracks explicitly selected Codex research threads and keeps their status in the tmux bar.

import argv
import envoy
import gleam/io
import gleam/string
import researchmon/cli.{Daemon, List, Sample, Status, Track, Untrack}
import researchmon/daemon
import researchmon/sample
import researchmon/socket
import researchmon/store

pub fn main() -> Nil {
  let home = store.home()
  case cli.parse(argv.load().arguments, envoy.get("CODEX_THREAD_ID")) {
    Error(usage) -> {
      io.println_error(usage)
      socket.halt(2)
    }
    Ok(Status) -> io.println(store.cached(home, socket.now_seconds()))
    Ok(List) -> store.tracked(home) |> string.join("\n") |> io.println
    Ok(Sample) ->
      io.println(sample.line(store.tracked(home), sample.socket_path()))
    Ok(Daemon) -> daemon.run(home)
    Ok(Track(id)) -> report(store.track(home, id))
    Ok(Untrack(id)) -> report(store.untrack(home, id))
  }
}

fn report(outcome: Result(Nil, a)) -> Nil {
  case outcome {
    Ok(Nil) -> Nil
    Error(error) -> io.println_error("researchmon: " <> string.inspect(error))
  }
}
