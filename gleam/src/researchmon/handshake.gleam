//// The client side of the RFC 6455 opening handshake.

import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/list
import gleam/result
import gleam/string

const guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

const max_headers = 16_384

pub type Response {
  Accepted(rest: BitArray)
  NeedMore
  Rejected(reason: String)
}

pub fn request(key: String) -> BitArray {
  <<
    "GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n":utf8,
    "Sec-WebSocket-Key: ":utf8, key:utf8,
    "\r\nSec-WebSocket-Version: 13\r\n\r\n":utf8,
  >>
}

pub fn accept(key: String) -> String {
  crypto.hash(crypto.Sha1, <<key:utf8, guid:utf8>>)
  |> bit_array.base64_encode(True)
}

/// Reads the server's response from what has arrived so far; bytes past the headers belong to the first frame.
pub fn read(buffer: BitArray, key: String) -> Response {
  case split_headers(buffer, 0), bit_array.byte_size(buffer) > max_headers {
    Ok(#(head, rest)), _ -> verdict(head, rest, key)
    Error(Nil), True -> Rejected("oversized handshake")
    Error(Nil), False -> NeedMore
  }
}

fn verdict(head: BitArray, rest: BitArray, key: String) -> Response {
  let lines =
    bit_array.to_string(head) |> result.unwrap("") |> string.split("\r\n")
  let upgraded = case lines {
    [status, ..] ->
      list.take(string.split(status, " "), 2) |> list.last == Ok("101")
    [] -> False
  }
  let fields =
    lines
    |> list.filter_map(string.split_once(_, ":"))
    |> list.map(fn(field) { #(string.lowercase(field.0), string.trim(field.1)) })
    |> dict.from_list
  case upgraded, dict.get(fields, "sec-websocket-accept") == Ok(accept(key)) {
    False, _ -> Rejected("not upgraded")
    True, False -> Rejected("bad accept key")
    True, True -> Accepted(rest)
  }
}

fn split_headers(
  buffer: BitArray,
  at: Int,
) -> Result(#(BitArray, BitArray), Nil) {
  use window <- result.try(bit_array.slice(buffer, at, 4))
  case window {
    <<"\r\n\r\n":utf8>> -> {
      let size = bit_array.byte_size(buffer)
      use head <- result.try(bit_array.slice(buffer, 0, at))
      use rest <- result.map(bit_array.slice(buffer, at + 4, size - at - 4))
      #(head, rest)
    }
    _ -> split_headers(buffer, at + 1)
  }
}
