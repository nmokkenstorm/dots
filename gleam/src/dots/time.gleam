//// Shared local/epoch time helpers across dots tools.

@external(erlang, "dots_time_ffi", "now_sec")
pub fn now_sec() -> Int

@external(erlang, "dots_time_ffi", "local_stamp")
pub fn local_stamp(
  stamp: String,
) -> Result(#(Int, Int, Int, Int, Int, Int, Int), Nil)

@external(erlang, "dots_time_ffi", "now_local")
pub fn now_local() -> #(Int, Int, Int, Int, Int, Int, Int)

@external(erlang, "dots_time_ffi", "format_hms_ms")
pub fn format_hms_ms(ms: Int) -> String

@external(erlang, "dots_time_ffi", "today_iso")
pub fn today_iso() -> String

@external(erlang, "dots_time_ffi", "now_hms")
pub fn now_hms() -> String
