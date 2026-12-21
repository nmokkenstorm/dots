-module(dots_http_ffi).
-export([send/6]).

%% Send an HTTP request via OTP httpc with TLS verification, no redirects,
%% timeout, and a streaming response size cap.
send(MethodBin, UrlBin, HeadersList, BodyBin, TimeoutMs, MaxBodyBytes) ->
    try
        _ = application:ensure_all_started(inets),
        _ = application:ensure_all_started(ssl),
        case method_atom(MethodBin) of
            {error, Msg} ->
                {error, {<<"other">>, Msg}};
            {ok, Method} ->
                Url = unicode:characters_to_list(UrlBin),
                Headers = [
                    {unicode:characters_to_list(K), unicode:characters_to_list(V)}
                    || {K, V} <- HeadersList
                ],
                Req = case Method of
                    get -> {Url, Headers};
                    head -> {Url, Headers};
                    delete -> {Url, Headers};
                    _ ->
                        ContentType = find_content_type(Headers),
                        Filtered = [
                            {K, V}
                            || {K, V} <- Headers,
                               string:lowercase(K) =/= "content-type"
                        ],
                        {Url, Filtered, ContentType, BodyBin}
                end,
                HttpOpts = [{timeout, TimeoutMs}, {autoredirect, false}] ++ ssl_opts(Url),
                Opts = [{sync, false}, {stream, self}, {body_format, binary}],
                case httpc:request(Method, Req, HttpOpts, Opts) of
                    {ok, ReqId} ->
                        Deadline = erlang:monotonic_time(millisecond) + TimeoutMs + 1000,
                        collect_start(ReqId, MaxBodyBytes, Deadline);
                    {error, Reason} ->
                        classify_error(Reason)
                end
        end
    catch _:CatchReason ->
        {error, {<<"other">>, fmt(CatchReason)}}
    end.

collect_start(ReqId, MaxBodyBytes, Deadline) ->
    Remaining = max(0, Deadline - erlang:monotonic_time(millisecond)),
    receive
        {http, {ReqId, stream_start, RespHeaders}} ->
            NormHeaders = norm_headers(RespHeaders),
            Status = case lists:keymember(<<"content-range">>, 1, NormHeaders) of
                true -> 206;
                false -> 200
            end,
            collect_chunks(ReqId, Status, NormHeaders, [], 0, MaxBodyBytes, Deadline);
        {http, {ReqId, {{_, Status, _}, RespHeaders, RespBody}}} ->
            case byte_size(RespBody) =< MaxBodyBytes of
                true -> {ok, {Status, norm_headers(RespHeaders), RespBody}};
                false -> {error, {<<"other">>, <<"response exceeded body size cap">>}}
            end;
        {http, {ReqId, {error, Reason}}} ->
            classify_error(Reason)
    after Remaining ->
        _ = httpc:cancel_request(ReqId),
        flush_http(ReqId),
        {error, {<<"timeout">>, <<>>}}
    end.

collect_chunks(ReqId, Status, NormHeaders, Chunks, Size, MaxBodyBytes, Deadline) ->
    Remaining = max(0, Deadline - erlang:monotonic_time(millisecond)),
    receive
        {http, {ReqId, stream, Chunk}} ->
            NextSize = Size + byte_size(Chunk),
            case NextSize =< MaxBodyBytes of
                true ->
                    collect_chunks(
                        ReqId, Status, NormHeaders, [Chunk | Chunks], NextSize, MaxBodyBytes, Deadline
                    );
                false ->
                    _ = httpc:cancel_request(ReqId),
                    flush_http(ReqId),
                    {error, {<<"other">>, <<"response exceeded body size cap">>}}
            end;
        {http, {ReqId, stream_end, _TrailHeaders}} ->
            {ok, {Status, NormHeaders, iolist_to_binary(lists:reverse(Chunks))}};
        {http, {ReqId, {error, Reason}}} ->
            classify_error(Reason)
    after Remaining ->
        _ = httpc:cancel_request(ReqId),
        flush_http(ReqId),
        {error, {<<"timeout">>, <<>>}}
    end.

flush_http(ReqId) ->
    receive
        {http, {ReqId, _}} -> flush_http(ReqId);
        {http, {ReqId, _, _}} -> flush_http(ReqId)
    after 0 ->
        ok
    end.

classify_error(timeout) ->
    {error, {<<"timeout">>, <<>>}};
classify_error({failed_connect, Details}) ->
    {error, {<<"connection_failed">>, fmt(Details)}};
classify_error(Reason) ->
    {error, {<<"other">>, fmt(Reason)}}.

norm_headers(Headers) ->
    [
        {unicode:characters_to_binary(string:lowercase(K)), unicode:characters_to_binary(V)}
        || {K, V} <- Headers
    ].

ssl_opts(Url) ->
    case string:prefix(string:lowercase(Url), "https://") of
        nomatch -> [];
        _ ->
            [{ssl, [
                {verify, verify_peer},
                ca_opt(),
                {customize_hostname_check, [
                    {match_fun, public_key:pkix_verify_hostname_match_fun(https)}
                ]}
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
