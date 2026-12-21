-module(dots_atproto_ffi).
-include_lib("public_key/include/public_key.hrl").
-export([
    generate_dpop_key/0,
    sign_dpop_proof/5,
    verify_dpop_proof/1,
    sha256_b64url/1,
    random_b64url/1,
    loopback_listen/0,
    loopback_accept/2,
    loopback_close/1,
    write_secret_atomic/2,
    build_create_record_body/3,
    build_put_record_body/4,
    build_delete_record_body/3,
    pad32/1
]).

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

%% Assemble {"repo": Did, "collection": Collection, "rkey": Rkey, "validate": false, "record": <decoded JSON>}.
build_put_record_body(DidBin, CollectionBin, RkeyBin, RecordJsonBin) ->
    try
        Record = json:decode(RecordJsonBin),
        Body = #{
            <<"repo">> => DidBin,
            <<"collection">> => CollectionBin,
            <<"rkey">> => RkeyBin,
            <<"validate">> => false,
            <<"record">> => Record
        },
        {ok, iolist_to_binary(json:encode(Body))}
    catch _:Reason ->
        {error, fmt(Reason)}
    end.

%% Assemble {"repo": Did, "collection": Collection, "rkey": Rkey}.
build_delete_record_body(DidBin, CollectionBin, RkeyBin) ->
    try
        Body = #{
            <<"repo">> => DidBin,
            <<"collection">> => CollectionBin,
            <<"rkey">> => RkeyBin
        },
        {ok, iolist_to_binary(json:encode(Body))}
    catch _:Reason ->
        {error, fmt(Reason)}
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
