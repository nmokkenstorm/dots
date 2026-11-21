//// The terminal: raw keys in, ANSI frames out.

pub type Size {
  Size(columns: Int, rows: Int)
}

@external(erlang, "teal_review_ffi", "start")
pub fn start() -> Nil

@external(erlang, "teal_review_ffi", "stop")
pub fn stop() -> Nil

@external(erlang, "teal_review_ffi", "next_key")
pub fn next_key(timeout_ms: Int) -> String

@external(erlang, "teal_review_ffi", "write")
pub fn write(text: String) -> Nil

@external(erlang, "teal_review_ffi", "size")
fn raw_size() -> #(Int, Int)

pub fn size() -> Size {
  let #(columns, rows) = raw_size()
  Size(columns, rows)
}

@external(erlang, "teal_review_ffi", "local_clock")
pub fn local_clock(stamp: String) -> String

@external(erlang, "teal_review_ffi", "run")
pub fn run(executable: String, args: List(String)) -> #(Int, String)
