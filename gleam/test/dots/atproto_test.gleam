import atproto/oauth/loopback
import atproto_core/did
import atproto_core/oauth/session.{RefreshToken}
import atproto_core/remote
import atproto_core/xrpc
import dots/atproto.{StoredSession}
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import gose
import gose/jose/jwk
import kryptos/ec
import simplifile

@external(erlang, "atproto_test_ffi", "file_mode")
fn file_mode(path: String) -> Result(Int, String)

pub fn loopback_client_id_test() {
  let cid =
    loopback.client_id(
      "http://127.0.0.1:4321/cb",
      "atproto repo:fm.teal.feed.play?action=create",
    )
  assert string.starts_with(cid, "http://localhost?")
  assert string.contains(cid, "redirect_uri=")
  assert string.contains(cid, "scope=")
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

pub fn session_save_0600_and_roundtrip_test() {
  let assert Ok(d) = did.parse("did:plc:ewvi7nxzyoun6zhxrhs64oiz")
  let assert Ok(pds) = remote.parse_origin("https://pds.example.com")
  let assert Ok(issuer) = remote.parse_origin("https://auth.example.com")
  let key_jwk = gose.generate_ec(ec.P256) |> jwk.to_json |> json.to_string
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
  let stored = StoredSession(verified, key_jwk)
  let path = "/tmp/dots-atproto-session-test.json"
  let _ = simplifile.delete(path)

  let assert Ok(Nil) = atproto.save_session(path, stored)
  // 0o600 == 384
  assert file_mode(path) == Ok(384)
  let assert Ok(decoded) = atproto.load_session(path)
  assert did.to_string(session.did(decoded.session)) == did.to_string(d)
  assert session.access_token(decoded.session) == "acc-1"
  assert session.refresh(decoded.session) == RefreshToken("ref-1")
  assert decoded.dpop_jwk == key_jwk
  let assert Ok(_) = jwk.from_json(decoded.dpop_jwk)

  let _ = simplifile.delete(path)
}
