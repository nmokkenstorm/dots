import gleam/bit_array
import gleam/string
import researchmon/handshake.{Accepted, NeedMore, Rejected}

const key = "dGhlIHNhbXBsZSBub25jZQ=="

pub fn accept_matches_rfc_6455_example_test() {
  assert handshake.accept(key) == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="
}

pub fn request_upgrades_to_websocket_test() {
  let assert Ok(text) = bit_array.to_string(handshake.request(key))
  assert string.starts_with(text, "GET / HTTP/1.1\r\n")
  assert string.contains(text, "Sec-WebSocket-Key: " <> key <> "\r\n")
  assert string.ends_with(text, "\r\n\r\n")
}

pub fn accepted_keeps_bytes_after_the_headers_test() {
  let response = <<
    "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nsec-websocket-accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n":utf8,
    129,
    0,
  >>
  assert handshake.read(response, key) == Accepted(<<129, 0>>)
}

pub fn partial_headers_need_more_test() {
  assert handshake.read(<<"HTTP/1.1 101 Switching":utf8>>, key) == NeedMore
}

pub fn rejections_test() {
  assert handshake.read(<<"HTTP/1.1 403 Forbidden\r\n\r\n":utf8>>, key)
    == Rejected("not upgraded")
  assert handshake.read(
      <<"HTTP/1.1 101 OK\r\nSec-WebSocket-Accept: nope\r\n\r\n":utf8>>,
      key,
    )
    == Rejected("bad accept key")
  assert handshake.read(<<0:size(16_385)-unit(8)>>, key)
    == Rejected("oversized handshake")
}
