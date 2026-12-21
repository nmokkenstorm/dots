//// BEAM/Erlang OAuth + DPoP runner and XRPC helper on top of atproto_core.

import atproto_core/did
import atproto_core/oauth/effect.{type Effect, Done, DpopProof, Fetch, FetchBits}
import atproto_core/oauth/flow
import atproto_core/oauth/resource
import atproto_core/oauth/session.{
  type Refresh, type VerifiedSession, NoRefreshToken, RefreshToken,
}
import atproto_core/oauth/tokens
import atproto_core/oauth/transport
import atproto_core/remote
import atproto_core/xrpc.{type TransportError}
import dots/http as dots_http
import dots/proc
import gleam/bit_array
import gleam/dynamic/decode
import gleam/http
import gleam/http/request.{type Request}
import gleam/http/response.{type Response, Response}
import gleam/int
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import simplifile

pub const default_resolver = "https://slingshot.microcosm.blue"

pub const default_scope = "atproto transition:generic"

pub type StoredSession {
  StoredSession(session: VerifiedSession, dpop_jwk: String)
}

type LoopbackSocket

@external(erlang, "dots_atproto_ffi", "generate_dpop_key")
pub fn generate_dpop_key() -> String

@external(erlang, "dots_atproto_ffi", "sign_dpop_proof")
pub fn sign_dpop_proof(
  jwk_json: String,
  method: String,
  url: String,
  nonce: Option(String),
  ath: Option(String),
) -> Result(String, String)

@external(erlang, "dots_atproto_ffi", "verify_dpop_proof")
pub fn verify_dpop_proof(jwt: String) -> Result(#(String, String), String)

@external(erlang, "dots_atproto_ffi", "sha256_b64url")
pub fn sha256_b64url(input: String) -> String

@external(erlang, "dots_atproto_ffi", "random_b64url")
pub fn random_b64url(bytes: Int) -> String

@external(erlang, "dots_atproto_ffi", "loopback_listen")
fn loopback_listen() -> Result(#(Int, LoopbackSocket), String)

@external(erlang, "dots_atproto_ffi", "loopback_accept")
fn loopback_accept(
  sock: LoopbackSocket,
  timeout_ms: Int,
) -> Result(String, String)

@external(erlang, "dots_atproto_ffi", "loopback_close")
fn loopback_close(sock: LoopbackSocket) -> Nil

@external(erlang, "dots_atproto_ffi", "write_secret_atomic")
fn write_secret_atomic(path: String, content: String) -> Result(Nil, String)

@external(erlang, "dots_atproto_ffi", "build_create_record_body")
fn build_create_record_body(
  did_str: String,
  collection: String,
  record_json: String,
) -> Result(String, String)

@external(erlang, "dots_atproto_ffi", "build_put_record_body")
fn build_put_record_body(
  did_str: String,
  collection: String,
  rkey: String,
  record_json: String,
) -> Result(String, String)

@external(erlang, "dots_atproto_ffi", "build_delete_record_body")
fn build_delete_record_body(
  did_str: String,
  collection: String,
  rkey: String,
) -> Result(String, String)

/// Interpret an `atproto_core` sans-IO `Effect` on BEAM using OTP httpc + ES256 DPoP.
pub fn run_effect(eff: Effect(a), dpop_jwk: String) -> a {
  case eff {
    Done(value) -> value
    Fetch(req, next) -> {
      let resp = send_string(req)
      run_effect(next(resp), dpop_jwk)
    }
    FetchBits(req, next) -> {
      let resp = send_bits(req)
      run_effect(next(resp), dpop_jwk)
    }
    DpopProof(method, url, nonce, ath, next) -> {
      let proof = sign_dpop_proof(dpop_jwk, method, url, nonce, ath)
      run_effect(next(proof), dpop_jwk)
    }
  }
}

/// Build an RFC 8252 / ATProto loopback native-client `client_id`.
pub fn loopback_client_id(redirect_uri: String, scope: String) -> String {
  "http://localhost?"
  <> uri.query_to_string([#("redirect_uri", redirect_uri), #("scope", scope)])
}

/// Run a full interactive loopback OAuth login against the account's PDS.
pub fn login(
  identifier: String,
  scope: String,
  open_browser: fn(String) -> Result(Nil, String),
) -> Result(StoredSession, String) {
  use #(port, sock) <- result.try(loopback_listen())
  let redirect_uri = "http://127.0.0.1:" <> int.to_string(port) <> "/cb"
  let client_id = loopback_client_id(redirect_uri, scope)
  let dpop_jwk = generate_dpop_key()
  let pkce_verifier = random_b64url(32)
  let pkce_challenge = sha256_b64url(pkce_verifier)
  let state = random_b64url(16)

  let start_res =
    flow.start(
      resolver: default_resolver,
      identifier: identifier,
      client_id: client_id,
      redirect_uri: redirect_uri,
      scope: scope,
      pkce_verifier: pkce_verifier,
      pkce_challenge: pkce_challenge,
      state: state,
      client_auth: transport.PublicClient,
    )
    |> run_effect(dpop_jwk)
    |> result.map_error(flow.start_error_to_string)

  case start_res {
    Error(err) -> {
      loopback_close(sock)
      Error(err)
    }
    Ok(#(auth_url, pending)) ->
      case open_browser(auth_url) {
        Error(err) -> {
          loopback_close(sock)
          Error(err)
        }
        Ok(Nil) -> {
          use raw_query <- result.try(loopback_accept(sock, 180_000))
          let query = uri.parse_query(raw_query) |> result.unwrap([])
          let cb_res =
            flow.callback(pending, query, transport.PublicClient)
            |> run_effect(dpop_jwk)
          use verified <- result.try(
            cb_res |> result.map_error(flow.callback_error_to_string),
          )
          Ok(StoredSession(session: verified, dpop_jwk: dpop_jwk))
        }
      }
  }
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
    build_create_record_body(did_str, collection, record_json)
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
    build_put_record_body(did_str, collection, rkey, record_json)
  })
}

/// Delete a record via `com.atproto.repo.deleteRecord`, refreshing once on expired token under a session lock.
pub fn delete_record(
  session_path: String,
  collection: String,
  rkey: String,
) -> Result(String, String) {
  post_authed(session_path, "com.atproto.repo.deleteRecord", fn(did_str) {
    build_delete_record_body(did_str, collection, rkey)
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
        let refreshed =
          tokens.refresh(current.session, transport.PublicClient)
          |> run_effect(current.dpop_jwk)
        use next_session <- result.try(
          refreshed |> result.map_error(session.token_error_to_string),
        )
        let next_stored = StoredSession(next_session, current.dpop_jwk)
        use _ <- result.try(save_session(session_path, next_stored))
        Ok(next_stored)
      }
    }
  })
}

fn parent_dir(path: String) -> String {
  case string.split(path, "/") |> reverse_drop_one {
    [] -> "."
    [""] -> "/"
    parts -> string.join(parts, "/")
  }
}

fn reverse_drop_one(parts: List(String)) -> List(String) {
  case parts {
    [] -> []
    [_] -> []
    [head, ..tail] -> [head, ..reverse_drop_one(tail)]
  }
}

fn post_xrpc(
  stored: StoredSession,
  nsid: String,
  build_body: fn(String) -> Result(String, String),
) -> Result(String, #(Bool, String)) {
  let did_str = did.to_string(session.did(stored.session))
  use body_str <- result.try(
    build_body(did_str)
    |> result.map_error(fn(e) { #(False, e) }),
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
  let access_token = session.access_token(stored.session)
  let ath = sha256_b64url(access_token)
  let sent =
    resource.send(req, pds: pds, access_token: access_token, ath: ath)
    |> run_effect(stored.dpop_jwk)
  case sent {
    Error(err) -> Error(#(False, resource.resource_error_to_string(err)))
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

fn send_string(
  req: Request(String),
) -> Result(Response(String), TransportError) {
  dots_http.send_string(req) |> result.map_error(map_http_error)
}

fn send_bits(
  req: Request(BitArray),
) -> Result(Response(BitArray), TransportError) {
  dots_http.send_bits(req) |> result.map_error(map_http_error)
}

fn map_http_error(err: dots_http.HttpError) -> TransportError {
  case err {
    dots_http.Timeout -> xrpc.Timeout
    dots_http.ConnectionFailed(detail) -> xrpc.ConnectionFailed(detail)
    dots_http.Other(detail) -> xrpc.Other(detail)
  }
}
