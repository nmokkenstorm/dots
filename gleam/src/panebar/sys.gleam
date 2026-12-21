//// Erlang FFI bindings for panebar: single-instance locking, parallel mapping, and process execution.

import dots/proc

pub type Lock =
  proc.Lock

pub fn halt(status: Int) -> Nil {
  proc.halt(status)
}

pub fn run_output(
  executable: String,
  args: List(String),
) -> Result(String, Int) {
  proc.run_output(executable, args)
}

pub fn run_status(executable: String, args: List(String)) -> Int {
  proc.run_status(executable, args)
}

pub fn hold_lock(path: String) -> Result(Lock, String) {
  proc.hold_lock(path)
}

pub fn probe_lock(path: String) -> Bool {
  proc.probe_lock(path)
}

pub fn parallel_map(items: List(a), fun: fn(a) -> b) -> List(b) {
  proc.parallel_map(items, fun)
}
