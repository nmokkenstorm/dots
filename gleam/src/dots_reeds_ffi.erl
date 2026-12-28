-module(dots_reeds_ffi).
-export([
    publish/4,
    start_whispers/2,
    whispers_snapshot/1,
    parse_whispers_page/1,
    http_get/1,
    post_whisper/4
]).

publish(TopicBin, BodyBin, KindBin, SenderBin) ->
    case os:find_executable("reeds") of
        false -> nil;
        Path ->
            Port = open_port(
                {spawn_executable, Path},
                [
                    {args, [<<"pub">>, TopicBin, BodyBin, KindBin]},
                    {env, [{"REEDS_SENDER", unicode:characters_to_list(SenderBin)}]},
                    exit_status,
                    stderr_to_stdout,
                    binary
                ]
            ),
            drain_pub(Port, erlang:monotonic_time(millisecond) + 5000),
            nil
    end.

drain_pub(Port, Deadline) ->
    Remaining = max(0, Deadline - erlang:monotonic_time(millisecond)),
    receive
        {Port, {data, _}} -> drain_pub(Port, Deadline);
        {Port, {exit_status, _}} -> ok
    after Remaining ->
        try port_close(Port) catch _:_ -> ok end
    end.

%% Background reeds whisper poller using dots_http_ffi (no curl fork).
start_whispers(PrefixBin, IntervalMs) ->
    Tid = ets:new(dots_reeds_whispers, [public, set]),
    ets:insert(Tid, {snapshot, {<<"init">>, []}}),
    Parent = self(),
    Prefix = unicode:characters_to_list(PrefixBin),
    SleepMs = max(IntervalMs, 2000),
    spawn_link(fun() ->
        poll_loop(Parent, Tid, Prefix, 0, [], <<"init">>, SleepMs)
    end),
    Tid.

whispers_snapshot(Tid) ->
    case ets:lookup(Tid, snapshot) of
        [{snapshot, Snap}] -> Snap;
        _ -> {<<"init">>, []}
    end.

poll_loop(Parent, Tid, Prefix, Cursor, Rows, State, SleepMs) ->
    {NextCursor, NextRows, NextState} = poll_pages(Prefix, Cursor, Rows, 10),
    Changed =
        NextState =/= State
        orelse length(NextRows) =/= length(Rows)
        orelse NextCursor =/= Cursor,
    ets:insert(Tid, {snapshot, {NextState, NextRows}}),
    case Changed of
        true -> dots_tui_ffi:wake(Parent);
        false -> ok
    end,
    timer:sleep(SleepMs),
    poll_loop(Parent, Tid, Prefix, NextCursor, NextRows, NextState, SleepMs).

poll_pages(_Prefix, Cursor, Rows, 0) -> {Cursor, Rows, <<"live">>};
poll_pages(Prefix, Cursor, Rows, PagesLeft) ->
    Base = case os:getenv("REEDS_URL") of
        false -> "http://localhost:7333";
        "" -> "http://localhost:7333";
        V -> V
    end,
    EncodedPrefix = uri_string:quote(Prefix),
    Url = unicode:characters_to_binary(
        Base ++ "/t/" ++ EncodedPrefix ++ "?since=" ++ integer_to_list(Cursor) ++ "&limit=500"
    ),
    case atproto_httpc_ffi:send(<<"get">>, Url, [], <<>>, 2000, 2097152) of
        {ok, {Status, _Headers, Body}} when Status >= 200, Status < 300 ->
            case parse_whispers_page(Body) of
                {ok, {NextSince, More, PageRows}} ->
                    Combined = Rows ++ PageRows,
                    Trimmed = case length(Combined) > 200 of
                        true -> lists:nthtail(length(Combined) - 200, Combined);
                        false -> Combined
                    end,
                    case More of
                        true -> poll_pages(Prefix, NextSince, Trimmed, PagesLeft - 1);
                        false -> {NextSince, Trimmed, <<"live">>}
                    end;
                {error, nil} -> {Cursor, Rows, <<"err">>}
            end;
        _ -> {Cursor, Rows, <<"down">>}
    end.

%% Parse reeds HTTP /t/<prefix> JSON response into {ok, {NextSince, More, [{TsMs, Kind, Topic, BodyText}]}}.
parse_whispers_page(RawBin) ->
    try
        Map = json:decode(RawBin),
        case Map of
            M when is_map(M) ->
                NextSince = maps:get(<<"next_since">>, M, 0),
                More = maps:get(<<"more">>, M, false) =:= true,
                Whispers = maps:get(<<"whispers">>, M, []),
                case is_integer(NextSince) andalso is_list(Whispers) of
                    true ->
                        Rows = lists:map(fun(W) ->
                            Ts = case maps:get(<<"ts">>, W, 0) of
                                N when is_integer(N) -> N;
                                _ -> 0
                            end,
                            Kind = to_bin(maps:get(<<"kind">>, W, <<>>)),
                            Topic = to_bin(maps:get(<<"topic">>, W, <<>>)),
                            Body = case maps:get(<<"body">>, W, <<>>) of
                                B when is_map(B) -> iolist_to_binary(json:encode(B));
                                B -> to_bin(B)
                            end,
                            {Ts, Kind, Topic, Body}
                        end, Whispers),
                        {ok, {NextSince, More, Rows}};
                    false -> {error, nil}
                end;
            _ -> {error, nil}
        end
    catch _:_ -> {error, nil}
    end.

to_bin(V) when is_binary(V) -> V;
to_bin(V) -> unicode:characters_to_binary(io_lib:format("~p", [V])).

base_url() ->
    case os:getenv("REEDS_URL") of
        false -> "http://localhost:7333";
        "" -> "http://localhost:7333";
        V -> string:trim(V, trailing, "/")
    end.

auth_headers() ->
    case os:getenv("REEDS_TOKEN") of
        false -> [];
        "" -> [];
        Tok -> [{<<"authorization">>, unicode:characters_to_binary("Bearer " ++ Tok)}]
    end.

http_get(PathBin) ->
    Url = unicode:characters_to_binary(base_url() ++ unicode:characters_to_list(PathBin)),
    case atproto_httpc_ffi:send(<<"get">>, Url, auth_headers(), <<>>, 1500, 1048576) of
        {ok, {Status, _Headers, Body}} when Status >= 200, Status < 300 ->
            {ok, Body};
        {ok, {Status, _Headers, _Body}} ->
            {error, unicode:characters_to_binary("http " ++ integer_to_list(Status))};
        {error, Reason} ->
            {error, to_bin(Reason)}
    end.

post_whisper(TopicBin, BodyBin, KindBin, SenderBin) ->
    EncodedTopic = uri_string:quote(unicode:characters_to_list(TopicBin)),
    Url = unicode:characters_to_binary(base_url() ++ "/t/" ++ EncodedTopic),
    Headers = [
        {<<"content-type">>, <<"application/json">>},
        {<<"x-reeds-sender">>, SenderBin},
        {<<"x-reeds-kind">>, KindBin}
    ] ++ auth_headers(),
    case atproto_httpc_ffi:send(<<"post">>, Url, Headers, BodyBin, 1500, 65536) of
        {ok, {Status, _Headers, _Resp}} when Status >= 200, Status < 300 ->
            {ok, nil};
        {ok, {Status, _Headers, _Resp}} ->
            {error, unicode:characters_to_binary("http " ++ integer_to_list(Status))};
        {error, Reason} ->
            {error, to_bin(Reason)}
    end.
