//// The sampler: one reading every few seconds while tmux is up, pushed straight into a tmux option.

import gleam/erlang/process
import gleam/io
import researchmon/sample
import researchmon/socket
import researchmon/status
import researchmon/store

const interval_ms = 5000

/// The bar reads `#{@research_line}`, so a redraw never forks anything; the file copy serves `researchmon status`.
pub fn run(home: String) -> Nil {
  case socket.hold_lock(home <> "/daemon.sock") {
    Error("already running") -> Nil
    Error(reason) ->
      io.println_error("researchmon: cannot take the daemon lock: " <> reason)
    Ok(_lock) -> {
      loop(home, sample.socket_path())
      show(home, status.disconnected)
    }
  }
}

fn loop(home: String, path: String) -> Nil {
  case socket.run("tmux", ["has-session"]) {
    0 -> {
      show(home, sample.line(store.tracked(home), path))
      process.sleep(interval_ms)
      loop(home, path)
    }
    _ -> Nil
  }
}

fn show(home: String, line: String) -> Nil {
  let _ = store.publish(home, line)
  let _ = socket.run("tmux", ["set-option", "-gq", "@research_line", line])
  Nil
}
