//// Shared OS/process helpers: subprocess execution, PID, halt, stdin, local date, atomic writes.

@external(erlang, "dots_proc_ffi", "run")
pub fn run(executable: String, args: List(String)) -> #(Int, String)

@external(erlang, "dots_proc_ffi", "run_output")
pub fn run_output(executable: String, args: List(String)) -> Result(String, Int)

@external(erlang, "dots_proc_ffi", "run_status")
pub fn run_status(executable: String, args: List(String)) -> Int

@external(erlang, "dots_proc_ffi", "run_status_timeout")
pub fn run_status_timeout(
  executable: String,
  args: List(String),
  timeout_ms: Int,
) -> Int

@external(erlang, "dots_proc_ffi", "pid")
pub fn pid() -> String

@external(erlang, "dots_proc_ffi", "halt")
pub fn halt(status: Int) -> Nil

@external(erlang, "dots_proc_ffi", "read_stdin")
pub fn read_stdin() -> String

@external(erlang, "dots_proc_ffi", "write_stdout")
pub fn write_stdout(text: String) -> Nil

@external(erlang, "dots_proc_ffi", "today_iso")
pub fn today_iso() -> String

@external(erlang, "dots_proc_ffi", "atomic_write")
pub fn atomic_write(path: String, content: String) -> Result(Nil, String)

@external(erlang, "dots_proc_ffi", "format_fixed")
pub fn format_fixed(value: Float, decimals: Int) -> String

@external(erlang, "dots_proc_ffi", "extract_json_object")
pub fn extract_json_object(raw: String, key: String) -> Result(String, Nil)
