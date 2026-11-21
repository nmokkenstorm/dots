//// Folds raw socket reads into whole messages, reassembling fragments and surfacing control frames.

import gleam/bit_array
import gleam/list
import researchmon/frame.{Complete, Frame, Invalid, Partial}

pub opaque type Inbox {
  Inbox(buffer: BitArray, fragments: BitArray)
}

pub type Event {
  Text(String)
  Ping(BitArray)
  Closed
  Problem(String)
}

pub fn new() -> Inbox {
  Inbox(<<>>, <<>>)
}

/// Everything that `bytes` completes, in order; nothing after a close or a protocol error is trusted.
pub fn feed(inbox: Inbox, bytes: BitArray) -> #(Inbox, List(Event)) {
  drain(Inbox(..inbox, buffer: <<inbox.buffer:bits, bytes:bits>>), [])
}

fn drain(inbox: Inbox, events: List(Event)) -> #(Inbox, List(Event)) {
  case frame.decode(inbox.buffer) {
    Partial -> #(inbox, list.reverse(events))
    Invalid(reason) -> #(inbox, list.reverse([Problem(reason), ..events]))
    Complete(Frame(final, opcode, payload), rest) -> {
      let next = Inbox(..inbox, buffer: rest)
      case opcode {
        8 -> #(next, list.reverse([Closed, ..events]))
        9 -> drain(next, [Ping(payload), ..events])
        10 -> drain(next, events)
        0 | 1 -> assemble(next, final, payload, events)
        _ -> #(next, list.reverse([Problem("unexpected frame"), ..events]))
      }
    }
  }
}

fn assemble(
  inbox: Inbox,
  final: Bool,
  payload: BitArray,
  events: List(Event),
) -> #(Inbox, List(Event)) {
  let message = <<inbox.fragments:bits, payload:bits>>
  case
    bit_array.byte_size(message) > frame.max_payload,
    final,
    bit_array.to_string(message)
  {
    True, _, _ -> #(
      inbox,
      list.reverse([Problem("oversized message"), ..events]),
    )
    False, False, _ -> drain(Inbox(..inbox, fragments: message), events)
    False, True, Ok(text) ->
      drain(Inbox(..inbox, fragments: <<>>), [Text(text), ..events])
    False, True, Error(Nil) -> #(
      inbox,
      list.reverse([Problem("message is not utf-8"), ..events]),
    )
  }
}
