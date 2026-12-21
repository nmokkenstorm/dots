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

@external(erlang, "dots_proc_ffi", "spawn_detached")
pub fn spawn_detached(
  executable: String,
  args: List(String),
) -> Result(Nil, String)

pub type Lock

@external(erlang, "dots_proc_ffi", "with_lock")
pub fn with_lock(
  dir: String,
  callback: fn() -> Result(a, String),
) -> Result(a, String)

@external(erlang, "dots_proc_ffi", "hold_lock")
pub fn hold_lock(path: String) -> Result(Lock, String)

@external(erlang, "dots_proc_ffi", "probe_lock")
pub fn probe_lock(path: String) -> Bool

@external(erlang, "dots_proc_ffi", "parallel_map")
pub fn parallel_map(items: List(a), fun: fn(a) -> b) -> List(b)

@external(erlang, "dots_proc_ffi", "mtime")
pub fn mtime(path: String) -> Result(Int, Nil)

@external(erlang, "dots_proc_ffi", "reeds_pub")
pub fn reeds_pub(
  topic: String,
  body: String,
  kind: String,
  sender: String,
) -> Nil

@external(erlang, "dots_proc_ffi", "json_update_list")
pub fn json_update_list(
  raw_json: String,
  key: String,
  add_items: List(String),
) -> String

@external(erlang, "dots_proc_ffi", "json_set_record_origin")
pub fn json_set_record_origin(
  row_json: String,
  url: String,
) -> Result(String, Nil)

@external(erlang, "dots_proc_ffi", "json_extract_record")
pub fn json_extract_record(row_json: String) -> Result(String, Nil)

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
