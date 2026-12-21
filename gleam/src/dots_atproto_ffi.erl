-module(dots_atproto_ffi).
-include_lib("public_key/include/public_key.hrl").
-export([
    generate_dpop_key/0,
    sign_dpop_proof/5,
    verify_dpop_proof/1,
    sha256_b64url/1,
    random_b64url/1,
    http_send/4,
    loopback_listen/0,
    loopback_accept/2,
    loopback_close/1,
    write_secret_atomic/2,
    build_create_record_body/3,
    pad32/1
]).

-define(MAX_BODY_BYTES, 2097152).
-define(HTTP_TIMEOUT_MS, 15000).

%% Generate a P-256 (ES256) keypair and serialize as a JWK JSON binary.
generate_dpop_key() ->
    {PubKey, PrivKey} = crypto:generate_key(ecdh, secp256r1),
    %% Uncompressed EC point: <<4, X:32/binary, Y:32/binary>>
    <<4, X:32/binary, Y:32/binary>> = PubKey,
    D = pad32(PrivKey),
    Jwk = #{
        <<"kty">> => <<"EC">>,
        <<"crv">> => <<"P-256">>,
        <<"x">> => b64url(X),
        <<"y">> => b64url(Y),
        <<"d">> => b64url(D)
    },
    iolist_to_binary(json:encode(Jwk)).

%% Sign an RFC 9449 DPoP proof JWT (ES256, raw 64-byte IEEE P1363 signature).
sign_dpop_proof(JwkJson, MethodBin, UrlBin, NonceOpt, AthOpt) ->
    try
        Jwk = json:decode(JwkJson),
        X = maps:get(<<"x">>, Jwk),
        Y = maps:get(<<"y">>, Jwk),
        D = unb64url(maps:get(<<"d">>, Jwk)),
        Header = #{
            <<"typ">> => <<"dpop+jwt">>,
            <<"alg">> => <<"ES256">>,
            <<"jwk">> => #{
                <<"kty">> => <<"EC">>,
                <<"crv">> => <<"P-256">>,
                <<"x">> => X,
                <<"y">> => Y
            }
        },
        Payload0 = #{
            <<"jti">> => random_b64url(16),
            <<"htm">> => MethodBin,
            <<"htu">> => UrlBin,
            <<"iat">> => erlang:system_time(second)
        },
        Payload1 = case NonceOpt of
            {some, N} -> Payload0#{<<"nonce">> => N};
            none -> Payload0
        end,
        Payload2 = case AthOpt of
            {some, A} -> Payload1#{<<"ath">> => A};
            none -> Payload1
        end,
        H64 = b64url(iolist_to_binary(json:encode(Header))),
        P64 = b64url(iolist_to_binary(json:encode(Payload2))),
        SigningInput = <<H64/binary, ".", P64/binary>>,
        DerSig = crypto:sign(ecdsa, sha256, SigningInput, [D, secp256r1]),
        #'ECDSA-Sig-Value'{r = R, s = S} = public_key:der_decode('ECDSA-Sig-Value', DerSig),
        RawSig = <<(pad32(binary:encode_unsigned(R)))/binary, (pad32(binary:encode_unsigned(S)))/binary>>,
        Sig64 = b64url(RawSig),
        {ok, <<SigningInput/binary, ".", Sig64/binary>>}
    catch _:Reason ->
        {error, fmt(Reason)}
    end.

%% Verify an ES256 DPoP proof JWT against its embedded public JWK and return {HeaderJson, PayloadJson}.
verify_dpop_proof(JwtBin) ->
    try
        [H64, P64, Sig64] = binary:split(JwtBin, <<".">>, [global]),
        HeaderJson = unb64url(H64),
        PayloadJson = unb64url(P64),
        Header = json:decode(HeaderJson),
        Jwk = maps:get(<<"jwk">>, Header),
        X = unb64url(maps:get(<<"x">>, Jwk)),
        Y = unb64url(maps:get(<<"y">>, Jwk)),
        <<R:256/unsigned-big-integer, S:256/unsigned-big-integer>> = unb64url(Sig64),
        DerSig = public_key:der_encode('ECDSA-Sig-Value', #'ECDSA-Sig-Value'{r = R, s = S}),
        PubPoint = <<4, (pad32(X))/binary, (pad32(Y))/binary>>,
        SigningInput = <<H64/binary, ".", P64/binary>>,
        case crypto:verify(ecdsa, sha256, SigningInput, DerSig, [PubPoint, secp256r1]) of
            true -> {ok, {HeaderJson, PayloadJson}};
            false -> {error, <<"invalid es256 signature">>}
        end
    catch _:Reason ->
        {error, fmt(Reason)}
    end.

sha256_b64url(Bin) ->
    b64url(crypto:hash(sha256, Bin)).

random_b64url(Bytes) ->
    b64url(crypto:strong_rand_bytes(Bytes)).

%% Send an HTTP request via OTP httpc with TLS verification, no redirects, 15s timeout, and streaming 2MB cap.
http_send(MethodBin, UrlBin, HeadersList, BodyBin) ->
    try
        _ = application:ensure_all_started(inets),
        _ = application:ensure_all_started(ssl),
        case method_atom(MethodBin) of
            {error, Msg} ->
                {error, {<<"other">>, Msg}};
            {ok, Method} ->
                Url = unicode:characters_to_list(UrlBin),
                Headers = [{unicode:characters_to_list(K), unicode:characters_to_list(V)} || {K, V} <- HeadersList],
                Req = case Method of
                    get -> {Url, Headers};
                    head -> {Url, Headers};
                    delete -> {Url, Headers};
                    _ ->
                        ContentType = find_content_type(Headers),
                        Filtered = [{K, V} || {K, V} <- Headers, string:lowercase(K) =/= "content-type"],
                        {Url, Filtered, ContentType, BodyBin}
                end,
                HttpOpts = [{timeout, ?HTTP_TIMEOUT_MS}, {autoredirect, false}] ++ ssl_opts(Url),
                Opts = [{sync, false}, {stream, self}, {body_format, binary}],
                case httpc:request(Method, Req, HttpOpts, Opts) of
                    {ok, ReqId} ->
                        Deadline = erlang:monotonic_time(millisecond) + ?HTTP_TIMEOUT_MS + 1000,
                        collect_http_start(ReqId, Deadline);
                    {error, Reason} ->
                        classify_http_error(Reason)
                end
        end
    catch _:CatchReason ->
        {error, {<<"other">>, fmt(CatchReason)}}
    end.

collect_http_start(ReqId, Deadline) ->
    Remaining = max(0, Deadline - erlang:monotonic_time(millisecond)),
    receive
        {http, {ReqId, stream_start, RespHeaders}} ->
            NormHeaders = norm_headers(RespHeaders),
            Status = case lists:keymember(<<"content-range">>, 1, NormHeaders) of
                true -> 206;
                false -> 200
            end,
            collect_http_chunks(ReqId, Status, NormHeaders, [], 0, Deadline);
        {http, {ReqId, {{_, Status, _}, RespHeaders, RespBody}}} ->
            case byte_size(RespBody) =< ?MAX_BODY_BYTES of
                true -> {ok, {Status, norm_headers(RespHeaders), RespBody}};
                false -> {error, {<<"other">>, <<"response exceeded 2MB cap">>}}
            end;
        {http, {ReqId, {error, Reason}}} ->
            classify_http_error(Reason)
    after Remaining ->
        _ = httpc:cancel_request(ReqId),
        flush_http(ReqId),
        {error, {<<"timeout">>, <<>>}}
    end.

collect_http_chunks(ReqId, Status, NormHeaders, Chunks, Size, Deadline) ->
    Remaining = max(0, Deadline - erlang:monotonic_time(millisecond)),
    receive
        {http, {ReqId, stream, Chunk}} ->
            NextSize = Size + byte_size(Chunk),
            case NextSize =< ?MAX_BODY_BYTES of
                true ->
                    collect_http_chunks(ReqId, Status, NormHeaders, [Chunk | Chunks], NextSize, Deadline);
                false ->
                    _ = httpc:cancel_request(ReqId),
                    flush_http(ReqId),
                    {error, {<<"other">>, <<"response exceeded 2MB cap">>}}
            end;
        {http, {ReqId, stream_end, _TrailHeaders}} ->
            {ok, {Status, NormHeaders, iolist_to_binary(lists:reverse(Chunks))}};
        {http, {ReqId, {error, Reason}}} ->
            classify_http_error(Reason)
    after Remaining ->
        _ = httpc:cancel_request(ReqId),
        flush_http(ReqId),
        {error, {<<"timeout">>, <<>>}}
    end.

flush_http(ReqId) ->
    receive
        {http, {ReqId, _}} -> flush_http(ReqId)
    after 0 ->
        ok
    end.

classify_http_error(timeout) ->
    {error, {<<"timeout">>, <<>>}};
classify_http_error({failed_connect, Details}) ->
    {error, {<<"connection_failed">>, fmt(Details)}};
classify_http_error(Reason) ->
    {error, {<<"other">>, fmt(Reason)}}.

norm_headers(Headers) ->
    [{unicode:characters_to_binary(string:lowercase(K)), unicode:characters_to_binary(V)} || {K, V} <- Headers].

ssl_opts(Url) ->
    case string:prefix(string:lowercase(Url), "https://") of
        nomatch -> [];
        _ ->
            [{ssl, [
                {verify, verify_peer},
                ca_opt(),
                {customize_hostname_check, [{match_fun, public_key:pkix_verify_hostname_match_fun(https)}]}
            ]}]
    end.

ca_opt() ->
    try
        {cacerts, public_key:cacerts_get()}
    catch _:_ ->
        case os:getenv("SSL_CERT_FILE") of
            false -> {cacerts, []};
            File -> {cacertfile, File}
        end
    end.

%% Bind a loopback listener on 127.0.0.1:0 for RFC 8252 OAuth callback.
loopback_listen() ->
    case gen_tcp:listen(0, [binary, {ip, {127, 0, 0, 1}}, {active, false}, {reuseaddr, true}, {packet, http_bin}]) of
        {ok, Sock} ->
            {ok, Port} = inet:port(Sock),
            {ok, {Port, Sock}};
        {error, Reason} ->
            {error, fmt(Reason)}
    end.

loopback_close(Sock) ->
    _ = gen_tcp:close(Sock),
    nil.

loopback_accept(ListenSock, TimeoutMs) ->
    Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
    try
        accept_loop(ListenSock, Deadline)
    after
        _ = gen_tcp:close(ListenSock)
    end.

accept_loop(ListenSock, Deadline) ->
    Remaining = Deadline - erlang:monotonic_time(millisecond),
    case Remaining =< 0 of
        true ->
            {error, <<"login timed out waiting for browser callback">>};
        false ->
            case gen_tcp:accept(ListenSock, Remaining) of
                {ok, Conn} ->
                    Outcome = handle_loopback_conn(Conn),
                    _ = gen_tcp:close(Conn),
                    case Outcome of
                        {done, Query} -> {ok, Query};
                        continue -> accept_loop(ListenSock, Deadline)
                    end;
                {error, timeout} ->
                    {error, <<"login timed out waiting for browser callback">>};
                {error, Reason} ->
                    {error, fmt(Reason)}
            end
    end.

handle_loopback_conn(Conn) ->
    case gen_tcp:recv(Conn, 0, 5000) of
        {ok, {http_request, 'GET', {abs_path, PathBin}, _}} ->
            drain_http_headers(Conn),
            {Path, Query} = split_path_query(PathBin),
            case Path of
                <<"/cb">> ->
                    {StatusLine, Html} = callback_response(Query),
                    send_http(Conn, StatusLine, Html),
                    {done, Query};
                _ ->
                    send_http(Conn, <<"404 Not Found">>, <<"">>),
                    continue
            end;
        _ ->
            continue
    end.

split_path_query(PathBin) ->
    case binary:split(PathBin, <<"?">>) of
        [P, Q] -> {P, Q};
        [P] -> {P, <<>>}
    end.

callback_response(Query) ->
    Params = case uri_string:dissect_query(Query) of
        {error, _, _} -> [];
        List -> List
    end,
    case lists:keymember(<<"error">>, 1, Params) of
        true ->
            {<<"400 Bad Request">>, <<"<html><body><h3>Authorization failed</h3><p>Check your terminal for details. You can close this tab.</p></body></html>">>};
        false ->
            {<<"200 OK">>, <<"<html><body><h3>Authenticated!</h3><p>You can close this tab.</p></body></html>">>}
    end.

send_http(Conn, StatusLine, Body) ->
    Resp = [
        <<"HTTP/1.1 ">>, StatusLine, <<"\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: ">>,
        integer_to_binary(byte_size(Body)), <<"\r\n\r\n">>, Body
    ],
    _ = gen_tcp:send(Conn, Resp),
    ok.

drain_http_headers(Conn) ->
    case gen_tcp:recv(Conn, 0, 1000) of
        {ok, http_eoh} -> ok;
        {ok, {http_header, _, _, _, _}} -> drain_http_headers(Conn);
        _ -> ok
    end.

%% Atomically write a secret file with 0600 permissions set before any secret bytes hit disk.
write_secret_atomic(PathBin, ContentBin) ->
    Path = unicode:characters_to_list(PathBin),
    Tmp = Path ++ ".tmp." ++ os:getpid() ++ "." ++ integer_to_list(erlang:unique_integer([positive])),
    case filelib:ensure_dir(Path) of
        ok ->
            case file:open(Tmp, [write, binary, exclusive]) of
                {ok, Fd} ->
                    case write_chmod_and_close(Fd, Tmp, ContentBin) of
                        ok ->
                            case file:rename(Tmp, Path) of
                                ok -> {ok, nil};
                                {error, Reason} ->
                                    _ = file:delete(Tmp),
                                    {error, fmt(Reason)}
                            end;
                        {error, Reason} ->
                            _ = file:delete(Tmp),
                            {error, fmt(Reason)}
                    end;
                {error, Reason} ->
                    {error, fmt(Reason)}
            end;
        {error, Reason} ->
            {error, fmt(Reason)}
    end.

write_chmod_and_close(Fd, Tmp, ContentBin) ->
    try
        ok = file:change_mode(Tmp, 8#0600),
        ok = file:write(Fd, ContentBin),
        ok = file:sync(Fd),
        ok = file:close(Fd),
        ok
    catch _:{badmatch, {error, Reason}} ->
        _ = file:close(Fd),
        {error, Reason}
    end.

%% Assemble {"repo": Did, "collection": Collection, "validate": false, "record": <decoded JSON>}.
build_create_record_body(DidBin, CollectionBin, RecordJsonBin) ->
    try
        Record = json:decode(RecordJsonBin),
        Body = #{
            <<"repo">> => DidBin,
            <<"collection">> => CollectionBin,
            <<"validate">> => false,
            <<"record">> => Record
        },
        {ok, iolist_to_binary(json:encode(Body))}
    catch _:Reason ->
        {error, fmt(Reason)}
    end.

method_atom(<<"get">>) -> {ok, get};
method_atom(<<"post">>) -> {ok, post};
method_atom(<<"put">>) -> {ok, put};
method_atom(<<"delete">>) -> {ok, delete};
method_atom(<<"head">>) -> {ok, head};
method_atom(<<"patch">>) -> {ok, patch};
method_atom(Other) -> {error, <<"unsupported http method: ", Other/binary>>}.

find_content_type([]) -> "application/octet-stream";
find_content_type([{K, V} | Rest]) ->
    case string:lowercase(K) of
        "content-type" -> V;
        _ -> find_content_type(Rest)
    end.

fmt(Term) ->
    unicode:characters_to_binary(io_lib:format("~p", [Term])).

b64url(Bin) ->
    B64 = base64:encode(Bin),
    binary:replace(
        binary:replace(
            binary:replace(B64, <<"+">>, <<"-">>, [global]),
            <<"/">>, <<"_">>, [global]
        ),
        <<"=">>, <<>>, [global]
    ).

unb64url(Bin) ->
    Std = binary:replace(binary:replace(Bin, <<"-">>, <<"+">>, [global]), <<"_">>, <<"/">>, [global]),
    Pad = case byte_size(Std) rem 4 of
        2 -> <<"==">>;
        3 -> <<"=">>;
        _ -> <<>>
    end,
    base64:decode(<<Std/binary, Pad/binary>>).

pad32(Bin) when byte_size(Bin) >= 32 -> Bin;
pad32(Bin) ->
    PadBits = (32 - byte_size(Bin)) * 8,
    <<0:PadBits, Bin/binary>>.
