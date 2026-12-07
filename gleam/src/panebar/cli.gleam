//// CLI argument parser for panebar.

pub type Command {
  Daemon
  Tick
  Status
}

const usage = "usage: panebar --daemon | tick | status"

pub fn parse(args: List(String)) -> Result(Command, String) {
  case args {
    ["--daemon"] | ["daemon"] -> Ok(Daemon)
    ["tick"] -> Ok(Tick)
    ["status"] | [] -> Ok(Status)
    _ -> Error(usage)
  }
}
