import atproto_core/did
import atproto_core/oauth/effect
import atproto_core/oauth/session.{RefreshToken}
import atproto_core/remote
import atproto_core/xrpc
import dots/atproto.{StoredSession}
import gleam/bit_array
import gleam/http/request
import gleam/option.{None, Some}
import gleam/string
import simplifile

@external(erlang, "dots_atproto_ffi", "pad32")
fn pad32(bin: BitArray) -> BitArray

@external(erlang, "dots_atproto_ffi", "http_send")
fn raw_http_send(
  method: String,
  url: String,
  headers: List(#(String, String)),
  body: BitArray,
) -> Result(#(Int, List(#(String, String)), BitArray), #(String, String))

@external(erlang, "atproto_test_ffi", "file_mode")
fn file_mode(path: String) -> Result(Int, String)

@external(erlang, "atproto_test_ffi", "loopback_stray_then_cb")
fn loopback_stray_then_cb() -> Result(String, String)

pub fn dpop_keygen_signing_and_verify_test() {
  let jwk = atproto.generate_dpop_key()
  assert string.contains(jwk, "\"kty\":\"EC\"")
  assert string.contains(jwk, "\"crv\":\"P-256\"")

  let ath = atproto.sha256_b64url("access-token")
  let assert Ok(jwt) =
    atproto.sign_dpop_proof(
      jwk,
      "POST",
      "https://pds.example/xrpc/com.atproto.repo.createRecord",
      Some("nonce-123"),
      Some(ath),
    )
  let assert [header_b64, payload_b64, sig_b64] = string.split(jwt, ".")
  assert header_b64 != ""
  assert payload_b64 != ""
  // 64-byte IEEE P1363 ES256 signature encodes to 86 base64url chars (no padding)
  assert string.length(sig_b64) == 86
  assert !string.contains(jwt, "=")

  // Cryptographically verify the ES256 signature and inspect decoded header + payload
  let assert Ok(#(header_json, payload_json)) = atproto.verify_dpop_proof(jwt)
  assert string.contains(header_json, "\"typ\":\"dpop+jwt\"")
  assert string.contains(header_json, "\"alg\":\"ES256\"")
  assert !string.contains(header_json, "\"d\":")
  assert string.contains(payload_json, "\"htm\":\"POST\"")
  assert string.contains(
    payload_json,
    "\"htu\":\"https://pds.example/xrpc/com.atproto.repo.createRecord\"",
  )
  assert string.contains(payload_json, "\"nonce\":\"nonce-123\"")
  assert string.contains(payload_json, "\"ath\":\"" <> ath <> "\"")

  // Tampering with the payload breaks signature verification
  let tampered = header_b64 <> "." <> payload_b64 <> "x." <> sig_b64
  assert case atproto.verify_dpop_proof(tampered) {
    Error(_) -> True
    Ok(_) -> False
  }
}

pub fn pad32_handles_leading_zero_bytes_test() {
  let short = <<1, 2, 3>>
  let padded = pad32(short)
  assert bit_array.byte_size(padded) == 32
  assert padded == <<0:size(232), 1, 2, 3>>
}

pub fn loopback_client_id_and_pkce_test() {
  let cid =
    atproto.loopback_client_id(
      "http://127.0.0.1:4321/cb",
      "atproto repo:fm.teal.feed.play?action=create",
    )
  assert string.starts_with(cid, "http://localhost?")
  assert string.contains(cid, "redirect_uri=")
  assert string.contains(cid, "scope=")
  assert string.length(atproto.sha256_b64url("verifier")) == 43
}

pub fn expired_token_detection_test() {
  assert atproto.is_expired_token(xrpc.BadStatus(401, None, None, ""))
  assert atproto.is_expired_token(xrpc.BadStatus(
    401,
    Some("invalid_token"),
    None,
    "",
  ))
  assert atproto.is_expired_token(xrpc.BadStatus(
    400,
    Some("ExpiredToken"),
    None,
    "",
  ))
  assert !atproto.is_expired_token(xrpc.BadStatus(
    400,
    Some("InvalidRequest"),
    None,
    "",
  ))
  assert !atproto.is_expired_token(xrpc.BadStatus(500, None, None, ""))
}

pub fn http_error_mapping_test() {
  // Unknown method is rejected, not silently downgraded to GET
  let assert Error(#("other", msg)) =
    raw_http_send("bogus", "http://127.0.0.1:1/", [], <<>>)
  assert string.contains(msg, "unsupported http method")

  // Connection refused maps cleanly to xrpc.ConnectionFailed via run_effect
  let assert Ok(req) = request.to("http://127.0.0.1:1/")
  let res =
    effect.fetch(req)
    |> atproto.run_effect(atproto.generate_dpop_key())
  assert case res {
    Error(xrpc.ConnectionFailed(_)) -> True
    _ -> False
  }
}

pub fn loopback_ignores_stray_requests_test() {
  assert loopback_stray_then_cb() == Ok("code=ok&state=s1")
}

pub fn session_save_0600_and_roundtrip_test() {
  let assert Ok(d) = did.parse("did:plc:ewvi7nxzyoun6zhxrhs64oiz")
  let assert Ok(pds) = remote.parse_origin("https://pds.example.com")
  let assert Ok(issuer) = remote.parse_origin("https://auth.example.com")
  let jwk = atproto.generate_dpop_key()
  let verified =
    session.restore(
      did: d,
      pds: pds,
      issuer: issuer,
      client_id: "http://localhost?scope=atproto",
      access_token: "acc-1",
      scope: "atproto",
      expires_in: 3600,
      refresh: RefreshToken("ref-1"),
    )
  let stored = StoredSession(verified, jwk)
  let path = "/tmp/dots-atproto-session-test.json"
  let _ = simplifile.delete(path)

  let assert Ok(Nil) = atproto.save_session(path, stored)
  // 0o600 == 384
  assert file_mode(path) == Ok(384)
  let assert Ok(decoded) = atproto.load_session(path)
  assert did.to_string(session.did(decoded.session)) == did.to_string(d)
  assert session.access_token(decoded.session) == "acc-1"
  assert session.refresh(decoded.session) == RefreshToken("ref-1")
  assert decoded.dpop_jwk == jwk

  let _ = simplifile.delete(path)
}
