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
