//// Shared zero-curses raw terminal runtime: alt screen, CSI/SS3 keys, size, and clock.

pub type Size {
  Size(columns: Int, rows: Int)
}

@external(erlang, "dots_tui_ffi", "with_raw")
pub fn with_raw(callback: fn() -> a) -> a

@external(erlang, "dots_tui_ffi", "next_key")
pub fn next_key(timeout_ms: Int) -> String

@external(erlang, "dots_tui_ffi", "write")
pub fn write(text: String) -> Nil

@external(erlang, "dots_tui_ffi", "size")
fn raw_size() -> #(Int, Int)

pub fn size() -> Size {
  let #(columns, rows) = raw_size()
  Size(columns, rows)
}

@external(erlang, "dots_tui_ffi", "now_hms")
pub fn now_hms() -> String

@external(erlang, "dots_tui_ffi", "sleep_ms")
pub fn sleep_ms(ms: Int) -> Nil

@external(erlang, "dots_tui_ffi", "stdin_is_tty")
pub fn stdin_is_tty() -> Bool
