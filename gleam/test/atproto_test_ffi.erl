-module(atproto_test_ffi).
-include_lib("kernel/include/file.hrl").
-export([file_mode/1, loopback_stray_then_cb/0]).

file_mode(PathBin) ->
    case file:read_file_info(unicode:characters_to_list(PathBin)) of
        {ok, #file_info{mode = Mode}} -> {ok, Mode band 8#777};
        {error, Reason} -> {error, unicode:characters_to_binary(io_lib:format("~p", [Reason]))}
    end.

%% Spawn a client that sends a stray /favicon.ico + closed preconnect before /cb?code=ok&state=s1.
loopback_stray_then_cb() ->
    {ok, {Port, Sock}} = dots_atproto_ffi:loopback_listen(),
    spawn(fun() ->
        %% 1. Speculative preconnect that closes without sending anything
        {ok, C0} = gen_tcp:connect({127, 0, 0, 1}, Port, [binary, {active, false}], 2000),
        gen_tcp:close(C0),
        %% 2. Stray /favicon.ico request
        {ok, C1} = gen_tcp:connect({127, 0, 0, 1}, Port, [binary, {active, false}], 2000),
        ok = gen_tcp:send(C1, <<"GET /favicon.ico HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n">>),
        {ok, Resp1} = gen_tcp:recv(C1, 0, 2000),
        true = binary:match(Resp1, <<"404 Not Found">>) =/= nomatch,
        gen_tcp:close(C1),
        %% 3. Real /cb callback
        {ok, C2} = gen_tcp:connect({127, 0, 0, 1}, Port, [binary, {active, false}], 2000),
        ok = gen_tcp:send(C2, <<"GET /cb?code=ok&state=s1 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n">>),
        {ok, Resp2} = gen_tcp:recv(C2, 0, 2000),
        true = binary:match(Resp2, <<"200 OK">>) =/= nomatch,
        gen_tcp:close(C2)
    end),
    dots_atproto_ffi:loopback_accept(Sock, 5000).
