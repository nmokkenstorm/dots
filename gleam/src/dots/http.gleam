//// Shared OTP `httpc` streaming client with TLS verification, no redirects, and 2MB cap.

import gleam/bit_array
import gleam/http
import gleam/http/request.{type Request}
import gleam/http/response.{type Response, Response}
import gleam/result
import gleam/string
import gleam/uri

pub const default_timeout_ms = 15_000

pub const default_max_body_bytes = 2_097_152

pub type HttpError {
  Timeout
  ConnectionFailed(String)
  Other(String)
}

@external(erlang, "dots_http_ffi", "send")
pub fn raw_send(
  method: String,
  url: String,
  headers: List(#(String, String)),
  body: BitArray,
  timeout_ms: Int,
  max_body_bytes: Int,
) -> Result(#(Int, List(#(String, String)), BitArray), #(String, String))

pub fn send_bits(
  req: Request(BitArray),
) -> Result(Response(BitArray), HttpError) {
  send_bits_with(req, default_timeout_ms, default_max_body_bytes)
}

pub fn send_bits_with(
  req: Request(BitArray),
  timeout_ms: Int,
  max_body_bytes: Int,
) -> Result(Response(BitArray), HttpError) {
  let method = http.method_to_string(req.method) |> string.lowercase
  let url = uri.to_string(request.to_uri(req))
  case
    raw_send(method, url, req.headers, req.body, timeout_ms, max_body_bytes)
  {
    Ok(#(status, headers, body)) -> Ok(Response(status, headers, body))
    Error(#("timeout", _)) -> Error(Timeout)
    Error(#("connection_failed", detail)) -> Error(ConnectionFailed(detail))
    Error(#(_, detail)) -> Error(Other(detail))
  }
}

pub fn send_string(
  req: Request(String),
) -> Result(Response(String), HttpError) {
  let bits_req = request.map(req, bit_array.from_string)
  use resp <- result.try(send_bits(bits_req))
  let body = bit_array.to_string(resp.body) |> result.unwrap("")
  Ok(Response(resp.status, resp.headers, body))
}
