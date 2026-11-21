//// Matching JSON-RPC replies to the request that is waiting for one.

import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}

pub type Reply(a) {
  NotOurs
  Answer(a)
  Failed
  Malformed
}

pub fn request(id: Int, method: String, params: json.Json) -> String {
  json.object([
    #("id", json.int(id)),
    #("method", json.string(method)),
    #("params", params),
  ])
  |> json.to_string
}

pub fn notification(method: String) -> String {
  json.object([#("method", json.string(method))]) |> json.to_string
}

/// Notifications and replies to other ids are skipped; a reply that is ours but unreadable is malformed, not ignored.
pub fn reply(text: String, id: Int, result: decode.Decoder(a)) -> Reply(a) {
  let envelope = {
    use reply_id <- decode.optional_field(
      "id",
      None,
      decode.optional(decode.int),
    )
    use failed <- decode.optional_field("error", False, decode.success(True))
    decode.success(#(reply_id, failed))
  }
  case json.parse(text, envelope) {
    Error(_) -> Malformed
    Ok(#(reply_id, failed)) ->
      answer(text, reply_id == Some(id), failed, result)
  }
}

fn answer(
  text: String,
  ours: Bool,
  failed: Bool,
  result: decode.Decoder(a),
) -> Reply(a) {
  case ours, failed, json.parse(text, decode.at(["result"], result)) {
    False, _, _ -> NotOurs
    True, True, _ -> Failed
    True, False, Ok(value) -> Answer(value)
    True, False, Error(_) -> Malformed
  }
}
