//// Erlang FFI bindings for panebar: single-instance locking, parallel mapping, and process execution.

import dots/proc

pub type Lock

@external(erlang, "panebar_ffi", "halt")
pub fn halt(status: Int) -> Nil

pub fn run_output(
  executable: String,
  args: List(String),
) -> Result(String, Int) {
  proc.run_output(executable, args)
}

pub fn run_status(executable: String, args: List(String)) -> Int {
  proc.run_status(executable, args)
}

@external(erlang, "panebar_ffi", "hold_lock")
pub fn hold_lock(path: String) -> Result(Lock, String)

@external(erlang, "panebar_ffi", "probe_lock")
pub fn probe_lock(path: String) -> Bool

@external(erlang, "panebar_ffi", "parallel_map")
pub fn parallel_map(items: List(a), fun: fn(a) -> b) -> List(b)
