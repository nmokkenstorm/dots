//// What a Codex thread is doing, as the bar counts it.

import gleam/dynamic/decode
import gleam/int
import gleam/list
import gleam/string

pub type ThreadStatus {
  Running
  Waiting
  Errored
  Idle
  Unloaded
  Unknown
}

pub const disconnected = "Research: disconnected"

const order = [Running, Waiting, Errored, Idle, Unloaded, Unknown]

/// Decodes the app-server's `thread.status`; an active thread blocked on a human counts as waiting, not running.
pub fn decoder() -> decode.Decoder(ThreadStatus) {
  use kind <- decode.optional_field("type", "", decode.string)
  use flags <- decode.optional_field(
    "activeFlags",
    [],
    decode.list(decode.string),
  )
  decode.success(classify(kind, flags))
}

fn classify(kind: String, flags: List(String)) -> ThreadStatus {
  case kind {
    "active" ->
      case
        list.any(flags, fn(flag) {
          flag == "waitingOnApproval" || flag == "waitingOnUserInput"
        })
      {
        True -> Waiting
        False -> Running
      }
    "idle" -> Idle
    "notLoaded" -> Unloaded
    "systemError" -> Errored
    _ -> Unknown
  }
}

fn label(status: ThreadStatus) -> String {
  case status {
    Running -> "running"
    Waiting -> "waiting"
    Errored -> "error"
    Idle -> "idle"
    Unloaded -> "unloaded"
    Unknown -> "unknown"
  }
}

/// The bar line: counts in a fixed order, kinds with no threads left out.
pub fn summary(statuses: List(ThreadStatus)) -> String {
  let parts =
    list.filter_map(order, fn(kind) {
      case list.count(statuses, fn(status) { status == kind }) {
        0 -> Error(Nil)
        count -> Ok(int.to_string(count) <> " " <> label(kind))
      }
    })
  "Research: "
  <> case parts {
    [] -> "none"
    _ -> string.join(parts, " | ")
  }
}
