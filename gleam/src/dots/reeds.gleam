//// Shared whisper network (reeds) client: publish + background HTTP poller.

pub type WhisperStore

@external(erlang, "dots_reeds_ffi", "publish")
pub fn publish(topic: String, body: String, kind: String, sender: String) -> Nil

@external(erlang, "dots_reeds_ffi", "start_whispers")
pub fn start_whispers(prefix: String, interval_ms: Int) -> WhisperStore

@external(erlang, "dots_reeds_ffi", "whispers_snapshot")
pub fn whispers_snapshot(
  store: WhisperStore,
) -> #(String, List(#(Int, String, String, String)))

@external(erlang, "dots_reeds_ffi", "http_get")
pub fn http_get(path: String) -> Result(String, String)

@external(erlang, "dots_reeds_ffi", "post_whisper")
pub fn post_whisper(
  topic: String,
  body: String,
  kind: String,
  sender: String,
) -> Result(Nil, String)
