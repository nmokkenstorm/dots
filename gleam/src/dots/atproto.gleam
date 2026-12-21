//// Thin ATProto OAuth session store + locked repo writer over `atproto_client`.

import atproto/httpc
import atproto/oauth/loopback
import atproto/oauth/resource
import atproto/oauth/tokens
import atproto/xrpc as client_xrpc
import atproto_core/did
import atproto_core/oauth/session.{
  type Refresh, type VerifiedSession, NoRefreshToken, RefreshToken,
}
import atproto_core/oauth/transport
import atproto_core/remote
import atproto_core/xrpc
import dots/proc
import gleam/bit_array
import gleam/dynamic/decode
import gleam/http
import gleam/http/request
import gleam/http/response.{Response}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gose
import gose/jose/jwk
import simplifile

pub const default_resolver = "https://slingshot.microcosm.blue"

pub type StoredSession {
  StoredSession(session: VerifiedSession, dpop_jwk: String)
}

@external(erlang, "dots_atproto_ffi", "write_secret_atomic")
fn write_secret_atomic(path: String, content: String) -> Result(Nil, String)

@external(erlang, "dots_atproto_ffi", "build_record_body")
fn build_record_body(
  did_str: String,
  collection: String,
  rkey: Option(String),
  record_json: String,
) -> Result(String, String)

/// Run a full interactive loopback OAuth login against the account's PDS.
pub fn login(
  identifier: String,
  scope: String,
  open_browser: fn(String) -> Result(Nil, String),
) -> Result(StoredSession, String) {
  let client = httpc.client()
  use authed <- result.try(
    loopback.login(
      client,
      resolver: default_resolver,
      identifier: identifier,
      scope: scope,
      timeout_ms: 180_000,
      open_browser: open_browser,
    )
    |> result.map_error(loopback.error_to_string),
  )
  let jwk_str = jwk.to_json(authed.dpop_key) |> json.to_string
  Ok(StoredSession(session: authed.session, dpop_jwk: jwk_str))
}

pub fn session_to_json(stored: StoredSession) -> String {
  let s = stored.session
  let refresh_json = case session.refresh(s) {
    RefreshToken(tok) -> json.string(tok)
    NoRefreshToken -> json.null()
  }
  json.object([
    #("did", json.string(did.to_string(session.did(s)))),
    #("pds", json.string(remote.origin_to_string(session.pds(s)))),
    #("issuer", json.string(remote.origin_to_string(session.issuer(s)))),
    #("client_id", json.string(session.client_id(s))),
    #("access_token", json.string(session.access_token(s))),
    #("scope", json.string(session.scope(s))),
    #("expires_in", json.int(session.expires_in(s))),
    #("refresh_token", refresh_json),
    #("dpop_jwk", json.string(stored.dpop_jwk)),
  ])
  |> json.to_string
}

pub fn session_from_json(raw: String) -> Result(StoredSession, String) {
  let decoder = {
    use did_str <- decode.field("did", decode.string)
    use pds_str <- decode.field("pds", decode.string)
    use issuer_str <- decode.field("issuer", decode.string)
    use client_id <- decode.field("client_id", decode.string)
    use access_token <- decode.field("access_token", decode.string)
    use scope <- decode.field("scope", decode.string)
    use expires_in <- decode.field("expires_in", decode.int)
    use refresh_opt <- decode.optional_field(
      "refresh_token",
      None,
      decode.optional(decode.string),
    )
    use dpop_jwk <- decode.field("dpop_jwk", decode.string)
    decode.success(#(
      did_str,
      pds_str,
      issuer_str,
      client_id,
      access_token,
      scope,
      expires_in,
      refresh_opt,
      dpop_jwk,
    ))
  }
  use fields <- result.try(
    json.parse(raw, decoder)
    |> result.map_error(fn(_) { "invalid oauth session json" }),
  )
  let #(
    did_str,
    pds_str,
    issuer_str,
    client_id,
    access_token,
    scope,
    expires_in,
    refresh_opt,
    dpop_jwk,
  ) = fields
  use parsed_did <- result.try(
    did.parse(did_str) |> result.map_error(did.did_error_to_string),
  )
  use parsed_pds <- result.try(
    remote.parse_origin(pds_str)
    |> result.map_error(remote.url_error_to_string),
  )
  use parsed_issuer <- result.try(
    remote.parse_origin(issuer_str)
    |> result.map_error(remote.url_error_to_string),
  )
  let refresh: Refresh = case refresh_opt {
    Some(t) if t != "" -> RefreshToken(t)
    _ -> NoRefreshToken
  }
  Ok(StoredSession(
    session: session.restore(
      did: parsed_did,
      pds: parsed_pds,
      issuer: parsed_issuer,
      client_id: client_id,
      access_token: access_token,
      scope: scope,
      expires_in: expires_in,
      refresh: refresh,
    ),
    dpop_jwk: dpop_jwk,
  ))
}

pub fn save_session(
  path: String,
  stored: StoredSession,
) -> Result(Nil, String) {
  write_secret_atomic(path, session_to_json(stored) <> "\n")
}

pub fn load_session(path: String) -> Result(StoredSession, String) {
  use raw <- result.try(
    simplifile.read(path)
    |> result.map_error(fn(e) { simplifile.describe_error(e) }),
  )
  session_from_json(raw)
}

/// Create a record via `com.atproto.repo.createRecord`, refreshing once on expired token under a session lock.
pub fn create_record(
  session_path: String,
  collection: String,
  record_json: String,
) -> Result(String, String) {
  post_authed(session_path, "com.atproto.repo.createRecord", fn(did_str) {
    build_record_body(did_str, collection, None, record_json)
  })
}

/// Upsert a record via `com.atproto.repo.putRecord`, refreshing once on expired token under a session lock.
pub fn put_record(
  session_path: String,
  collection: String,
  rkey: String,
  record_json: String,
) -> Result(String, String) {
  post_authed(session_path, "com.atproto.repo.putRecord", fn(did_str) {
    build_record_body(did_str, collection, Some(rkey), record_json)
  })
}

/// Delete a record via `com.atproto.repo.deleteRecord`, refreshing once on expired token under a session lock.
pub fn delete_record(
  session_path: String,
  collection: String,
  rkey: String,
) -> Result(String, String) {
  post_authed(session_path, "com.atproto.repo.deleteRecord", fn(did_str) {
    Ok(
      json.object([
        #("repo", json.string(did_str)),
        #("collection", json.string(collection)),
        #("rkey", json.string(rkey)),
      ])
      |> json.to_string,
    )
  })
}

fn post_authed(
  session_path: String,
  nsid: String,
  build_body: fn(String) -> Result(String, String),
) -> Result(String, String) {
  use stored <- result.try(load_session(session_path))
  case post_xrpc(stored, nsid, build_body) {
    Ok(resp) -> Ok(resp)
    Error(#(False, msg)) -> Error(msg)
    Error(#(True, _)) -> {
      use next_stored <- result.try(refresh_under_lock(session_path, stored))
      post_xrpc(next_stored, nsid, build_body)
      |> result.map_error(fn(e) { e.1 })
    }
  }
}

fn refresh_under_lock(
  session_path: String,
  stale: StoredSession,
) -> Result(StoredSession, String) {
  proc.with_lock(parent_dir(session_path), fn() {
    use current <- result.try(load_session(session_path))
    let already_rotated =
      session.access_token(current.session)
      != session.access_token(stale.session)
    case already_rotated {
      True -> Ok(current)
      False -> {
        use key <- result.try(parse_dpop_key(current.dpop_jwk))
        use next_session <- result.try(
          tokens.refresh(
            httpc.client(),
            session: current.session,
            dpop_key: key,
            client_auth: transport.PublicClient,
          )
          |> result.map_error(tokens.token_error_to_string),
        )
        let next_stored = StoredSession(next_session, current.dpop_jwk)
        use _ <- result.try(save_session(session_path, next_stored))
        Ok(next_stored)
      }
    }
  })
}

fn parse_dpop_key(jwk_json: String) -> Result(gose.Key(String), String) {
  jwk.from_json(jwk_json) |> result.map_error(gose.error_message)
}

fn parent_dir(path: String) -> String {
  let trimmed = trim_trailing_slashes(path)
  case string.split(trimmed, "/") |> list.reverse {
    [] | [_] -> "."
    [_, ""] -> "/"
    [_, ..rest] -> rest |> list.reverse |> string.join("/")
  }
}

fn trim_trailing_slashes(path: String) -> String {
  case path != "/" && string.ends_with(path, "/") {
    True -> trim_trailing_slashes(string.drop_end(path, 1))
    False -> path
  }
}

fn post_xrpc(
  stored: StoredSession,
  nsid: String,
  build_body: fn(String) -> Result(String, String),
) -> Result(String, #(Bool, String)) {
  use key <- result.try(
    parse_dpop_key(stored.dpop_jwk) |> result.map_error(fn(e) { #(False, e) }),
  )
  let did_str = did.to_string(session.did(stored.session))
  use body_str <- result.try(
    build_body(did_str) |> result.map_error(fn(e) { #(False, e) }),
  )
  let pds = session.pds(stored.session)
  let url = xrpc.url(remote.origin_to_string(pds), nsid, [])
  use req0 <- result.try(
    request.to(url)
    |> result.map_error(fn(_) { #(False, "invalid xrpc url: " <> url) }),
  )
  let req =
    req0
    |> request.set_method(http.Post)
    |> request.set_header("content-type", "application/json")
    |> request.set_body(bit_array.from_string(body_str))
  let authed_client =
    resource.client(httpc.client(), session: stored.session, dpop_key: key)
  case authed_client.send(req) {
    Error(err) -> Error(#(False, client_xrpc.transport_error_to_string(err)))
    Ok(resp) -> {
      let text = bit_array.to_string(resp.body) |> result.unwrap("")
      case xrpc.check_ok(Response(resp.status, resp.headers, text)) {
        Ok(ok_resp) -> Ok(ok_resp.body)
        Error(err) -> Error(#(is_expired_token(err), xrpc.describe(err)))
      }
    }
  }
}

pub fn is_expired_token(err: xrpc.XrpcError) -> Bool {
  case err {
    xrpc.BadStatus(401, _, _, _) -> True
    xrpc.BadStatus(_, Some("ExpiredToken"), _, _) -> True
    xrpc.BadStatus(_, Some("invalid_token"), _, _) -> True
    _ -> False
  }
}
