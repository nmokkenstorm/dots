//// Gleam daemon that populates tmux top pane borders with per-pane git status,
//// project colors/prefixes, shortened directories, and normalized command names.

import argv
import gleam/io
import panebar/cli.{Daemon, Status, Tick}
import panebar/daemon
import panebar/sys

pub fn main() -> Nil {
  case cli.parse(argv.load().arguments) {
    Error(usage) -> {
      io.println_error(usage)
      sys.halt(2)
    }
    Ok(Daemon) -> daemon.run()
    Ok(Tick) -> daemon.tick()
    Ok(Status) -> io.println(daemon.status())
  }
}
