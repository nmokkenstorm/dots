-module(train_ffi).
-export([
    with_lock/2,
    mtime/1,
    touch/1,
    now_sec/0,
    stdin_is_tty/0,
    run_step/1,
    start_heartbeat/1,
    parallel_map/2,
    format_hms_ms/1,
    reeds_pub/4,
    parse_whispers_page/1
]).

-include_lib("kernel/include/file.hrl").

%% Atomic mkdir lock with retry and 30s stale-lock reclaim.
with_lock(DirBin, Callback) ->
    LockDir = unicode:characters_to_list(DirBin) ++ "/.lock",
    ok = filelib:ensure_dir(LockDir),
    acquire_lock(LockDir, 0),
    try
        Callback()
    after
        _ = file:del_dir(LockDir)
    end.

acquire_lock(LockDir, Attempts) ->
    case file:make_dir(LockDir) of
        ok -> ok;
        {error, eexist} ->
            case mtime_list(LockDir) of
                {ok, T} when Attempts > 5 ->
                    case erlang:system_time(second) - T > 30 of
                        true -> _ = file:del_dir(LockDir);
                        false -> ok
                    end;
                _ -> ok
            end,
            timer:sleep(10),
            acquire_lock(LockDir, Attempts + 1);
        _ -> ok
    end.

mtime(PathBin) -> mtime_list(unicode:characters_to_list(PathBin)).

mtime_list(Path) ->
    case file:read_file_info(Path, [{time, posix}]) of
        {ok, #file_info{mtime = Mtime}} -> {ok, Mtime};
        _ -> {error, nil}
    end.

touch(PathBin) ->
    Path = unicode:characters_to_list(PathBin),
    ok = filelib:ensure_dir(Path),
    _ = file:write_file(Path, <<>>),
    nil.

now_sec() -> erlang:system_time(second).

stdin_is_tty() ->
    case io:columns() of
        {ok, _} -> true;
        _ -> false
    end.

%% Run a bash step command, streaming output to stderr while capturing a tail for detail.
run_step(CmdBin) ->
    Bash = case os:find_executable("bash") of
        false -> "/bin/bash";
        P -> P
    end,
    Port = open_port(
        {spawn_executable, Bash},
        [{args, ["-c", unicode:characters_to_list(CmdBin)]},
         exit_status, stderr_to_stdout, binary]
    ),
    collect_step(Port, <<>>).

collect_step(Port, Tail) ->
    receive
        {Port, {data, Chunk}} ->
            _ = io:put_chars(standard_error, Chunk),
            Combined = <<Tail/binary, Chunk/binary>>,
            Trimmed = case byte_size(Combined) > 1024 of
                true -> binary:part(Combined, byte_size(Combined) - 1024, 1024);
                false -> Combined
            end,
            collect_step(Port, Trimmed);
        {Port, {exit_status, Status}} ->
            {Status, Tail}
    end.

start_heartbeat(DirBin) ->
    Path = <<DirBin/binary, "/heartbeat">>,
    spawn(fun() -> heartbeat_loop(Path) end),
    nil.

heartbeat_loop(Path) ->
    touch(Path),
    timer:sleep(15000),
    heartbeat_loop(Path).

parallel_map(Items, Fun) ->
    Parent = self(),
    Refs = lists:map(
        fun(Item) ->
            Ref = make_ref(),
            spawn_link(fun() -> Parent ! {Ref, Fun(Item)} end),
            Ref
        end,
        Items
    ),
    lists:map(
        fun(Ref) ->
            receive {Ref, Result} -> Result end
        end,
        Refs
    ).

format_hms_ms(Ms) ->
    Secs = Ms div 1000,
    {_, {H, M, S}} = calendar:system_time_to_local_time(Secs, second),
    unicode:characters_to_binary(io_lib:format("~2..0B:~2..0B:~2..0B", [H, M, S])).

reeds_pub(TopicBin, BodyBin, KindBin, SenderBin) ->
    case os:find_executable("reeds") of
        false -> nil;
        Path ->
            Port = open_port(
                {spawn_executable, Path},
                [{args, ["pub", unicode:characters_to_list(TopicBin),
                         unicode:characters_to_list(BodyBin),
                         unicode:characters_to_list(KindBin)]},
                 {env, [{"REEDS_SENDER", unicode:characters_to_list(SenderBin)}]},
                 exit_status, stderr_to_stdout, binary]
            ),
            drain_port(Port, 5000),
            nil
    end.

drain_port(Port, Timeout) ->
    receive
        {Port, {data, _}} -> drain_port(Port, Timeout);
        {Port, {exit_status, _}} -> ok
    after Timeout ->
        try port_close(Port) catch _:_ -> ok end
    end.

%% Parse reeds HTTP /t/<prefix> JSON response into {ok, {NextSince, More, [{TsMs, Kind, Topic, BodyText}]}}.
parse_whispers_page(RawBin) ->
    try
        Map = json:decode(RawBin),
        NextSince = maps:get(<<"next_since">>, Map, 0),
        More = maps:get(<<"more">>, Map, false) =:= true,
        Whispers = maps:get(<<"whispers">>, Map, []),
        Rows = lists:map(fun(W) ->
            Ts = case maps:get(<<"ts">>, W, 0) of N when is_integer(N) -> N; _ -> 0 end,
            Kind = to_bin(maps:get(<<"kind">>, W, <<>>)),
            Topic = to_bin(maps:get(<<"topic">>, W, <<>>)),
            Body = case maps:get(<<"body">>, W, <<>>) of
                B when is_map(B) -> iolist_to_binary(json:encode(B));
                B -> to_bin(B)
            end,
            {Ts, Kind, Topic, Body}
        end, Whispers),
        {ok, {NextSince, More, Rows}}
    catch _:_ -> {error, nil}
    end.

to_bin(V) when is_binary(V) -> V;
to_bin(V) -> unicode:characters_to_binary(io_lib:format("~p", [V])).
