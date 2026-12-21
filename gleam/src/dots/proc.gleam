//// Shared process execution (PATH + Homebrew fallback, 15s timeout) and OS PID helper.

@external(erlang, "dots_proc_ffi", "run")
pub fn run(executable: String, args: List(String)) -> #(Int, String)

@external(erlang, "dots_proc_ffi", "run_output")
pub fn run_output(executable: String, args: List(String)) -> Result(String, Int)

@external(erlang, "dots_proc_ffi", "run_status")
pub fn run_status(executable: String, args: List(String)) -> Int

@external(erlang, "dots_proc_ffi", "pid")
pub fn pid() -> String
