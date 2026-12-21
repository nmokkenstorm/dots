-module(train_ffi).
-behaviour(gen_event).
-export([
    with_lock/2,
    mtime/1,
    touch/1,
    now_sec/0,
    stdin_is_tty/0,
    install_signal_handler/1,
    run_step/1,
    start_heartbeat/1,
    parallel_map/2,
    format_hms_ms/1,
    reeds_pub/4,
    start_whispers/2,
    whispers_snapshot/1,
    parse_whispers_page/1,
    init/1,
    handle_event/2,
    handle_call/2,
    handle_info/2,
    terminate/2,
    code_change/3
]).

-include_lib("kernel/include/file.hrl").

%% Atomic mkdir lock with retry cap, proper error propagation, and TOCTOU-safe stale reclaim.
with_lock(DirBin, Callback) ->
    LockDir = unicode:characters_to_list(DirBin) ++ "/.lock",
    case filelib:ensure_dir(LockDir) of
        ok ->
            case acquire_lock(LockDir, 0) of
                ok ->
                    try
                        Callback()
                    after
                        _ = file:del_dir(LockDir)
                    end;
                {error, Reason} -> {error, Reason}
            end;
        {error, Reason} ->
            {error, fmt_err(Reason)}
    end.

acquire_lock(_LockDir, Attempts) when Attempts >= 500 ->
    {error, <<"lock timeout">>};
acquire_lock(LockDir, Attempts) ->
    case file:make_dir(LockDir) of
        ok -> ok;
        {error, eexist} ->
            case mtime_list(LockDir) of
                {ok, T} when Attempts > 5 ->
                    case erlang:system_time(second) - T > 30 of
                        true ->
                            %% Atomic rename avoids TOCTOU race where two processes delete a fresh lock.
                            Nonce = os:getpid() ++ "." ++ integer_to_list(erlang:unique_integer([positive])),
                            Stale = LockDir ++ ".stale." ++ Nonce,
                            case file:rename(LockDir, Stale) of
                                ok -> _ = file:del_dir(Stale);
                                _ -> ok
                            end;
                        false -> ok
                    end;
                _ -> ok
            end,
            timer:sleep(10),
            acquire_lock(LockDir, Attempts + 1);
        {error, Reason} ->
            {error, fmt_err(Reason)}
    end.

mtime(PathBin) -> mtime_list(unicode:characters_to_list(PathBin)).

mtime_list(Path) ->
    case file:read_file_info(Path, [{time, posix}]) of
        {ok, #file_info{mtime = Mtime}} -> {ok, Mtime};
        _ -> {error, nil}
    end.

touch(PathBin) ->
    Path = unicode:characters_to_list(PathBin),
    case filelib:ensure_dir(Path) of
        ok ->
            _ = file:write_file(Path, <<>>),
            nil;
        _ -> nil
    end.

now_sec() -> erlang:system_time(second).

stdin_is_tty() ->
    case io:columns() of
        {ok, _} -> true;
        _ -> false
    end.

%% Install SIGTERM/SIGHUP/SIGQUIT handler that kills active step process groups and runs OnInterrupt.
install_signal_handler(OnInterrupt) ->
    ensure_pgid_table(),
    lists:foreach(
        fun(Sig) -> try os:set_signal(Sig, handle) catch _:_ -> ok end end,
        [sigterm, sighup, sigquit]
    ),
    _ = gen_event:swap_handler(erl_signal_server, {?MODULE, swap}, {?MODULE, OnInterrupt}),
    nil.

ensure_pgid_table() ->
    case ets:whereis(train_active_pgids) of
        undefined -> ets:new(train_active_pgids, [named_table, public, set]);
        _ -> ok
    end.

init({OnInterrupt, _}) -> {ok, OnInterrupt};
init(OnInterrupt) -> {ok, OnInterrupt}.

handle_event(sigterm, OnInterrupt) ->
    abort_active_steps(OnInterrupt, 143),
    {ok, OnInterrupt};
handle_event(sighup, OnInterrupt) ->
    abort_active_steps(OnInterrupt, 129),
    {ok, OnInterrupt};
handle_event(sigquit, OnInterrupt) ->
    abort_active_steps(OnInterrupt, 131),
    {ok, OnInterrupt};
handle_event(_Event, State) ->
    {ok, State}.

handle_call(_Req, State) -> {ok, ok, State}.
handle_info(_Info, State) -> {ok, State}.
terminate(_Reason, _State) -> ok.
code_change(_Old, State, _Extra) -> {ok, State}.

abort_active_steps(OnInterrupt, ExitCode) ->
    case ets:whereis(train_active_pgids) of
        undefined -> ok;
        Tid ->
            lists:foreach(fun({Pid}) ->
                _ = os:cmd("kill -TERM -" ++ integer_to_list(Pid) ++ " 2>/dev/null"),
                _ = os:cmd("kill -TERM " ++ integer_to_list(Pid) ++ " 2>/dev/null")
            end, ets:tab2list(Tid))
    end,
    try OnInterrupt() catch _:_ -> ok end,
    erlang:halt(ExitCode).

%% Run a bash step command in its own process group, streaming output to stderr
%% while keeping a UTF-8-safe tail (last 10 lines, max 500 graphemes).
run_step(CmdBin) ->
    ensure_pgid_table(),
    Bash = case os:find_executable("bash") of false -> "/bin/bash"; P -> P end,
    {Exe, Args} = case os:find_executable("perl") of
        false -> {Bash, ["-c", unicode:characters_to_list(CmdBin)]};
        Perl -> {Perl, ["-e", "setpgrp(0,0); exec @ARGV", Bash, "-c", unicode:characters_to_list(CmdBin)]}
    end,
    Port = open_port({spawn_executable, Exe}, [{args, Args}, exit_status, stderr_to_stdout, binary]),
    OsPid = case erlang:port_info(Port, os_pid) of
        {os_pid, P0} -> ets:insert(train_active_pgids, {P0}), P0;
        _ -> undefined
    end,
    try
        collect_step(Port, <<>>)
    after
        case OsPid of
            undefined -> ok;
            P1 -> ets:delete(train_active_pgids, P1)
        end
    end.

collect_step(Port, Acc) ->
    receive
        {Port, {data, Chunk}} ->
            _ = io:put_chars(standard_error, Chunk),
            collect_step(Port, keep_tail_utf8(<<Acc/binary, Chunk/binary>>));
        {Port, {exit_status, Status}} ->
            {Status, safe_utf8_tail(Acc, 500)}
    end.

keep_tail_utf8(Bin) when byte_size(Bin) =< 8192 -> Bin;
keep_tail_utf8(Bin) ->
    Lines = binary:split(Bin, <<"\n">>, [global]),
    Kept = case length(Lines) > 12 of
        true -> lists:nthtail(length(Lines) - 12, Lines);
        false -> Lines
    end,
    iolist_to_binary(lists:join(<<"\n">>, Kept)).

safe_utf8_tail(Bin, MaxChars) ->
    Str = decode_utf8_lossy(Bin),
    Lines = string:split(Str, "\n", all),
    LastLines = case length(Lines) > 10 of
        true -> lists:nthtail(length(Lines) - 10, Lines);
        false -> Lines
    end,
    Joined = lists:flatten(lists:join("\n", LastLines)),
    Len = string:length(Joined),
    Trimmed = case Len > MaxChars of
        true -> string:slice(Joined, Len - MaxChars, MaxChars);
        false -> Joined
    end,
    unicode:characters_to_binary(Trimmed).

decode_utf8_lossy(Bin) ->
    case unicode:characters_to_list(Bin, utf8) of
        List when is_list(List) -> List;
        {incomplete, Good, _} -> Good;
        {error, Good, <<_, Rest/binary>>} -> Good ++ decode_utf8_lossy(Rest);
        {error, Good, <<>>} -> Good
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
            Deadline = erlang:monotonic_time(millisecond) + 5000,
            drain_port(Port, Deadline),
            nil
    end.

drain_port(Port, Deadline) ->
    Remaining = max(0, Deadline - erlang:monotonic_time(millisecond)),
    receive
        {Port, {data, _}} -> drain_port(Port, Deadline);
        {Port, {exit_status, _}} -> ok
    after Remaining ->
        try port_close(Port) catch _:_ -> ok end
    end.

%% Background reeds whisper poller so watch never blocks on keypresses.
start_whispers(PrefixBin, IntervalMs) ->
    Tid = ets:new(train_whispers, [public, set]),
    ets:insert(Tid, {snapshot, {<<"init">>, []}}),
    Parent = self(),
    Prefix = unicode:characters_to_list(PrefixBin),
    SleepMs = max(IntervalMs, 2000),
    spawn_link(fun() -> whisper_poll_loop(Parent, Tid, Prefix, 0, [], <<"init">>, SleepMs) end),
    Tid.

whispers_snapshot(Tid) ->
    case ets:lookup(Tid, snapshot) of
        [{snapshot, Snap}] -> Snap;
        _ -> {<<"init">>, []}
    end.

whisper_poll_loop(Parent, Tid, Prefix, Cursor, Rows, State, SleepMs) ->
    {NextCursor, NextRows, NextState} = poll_pages(Prefix, Cursor, Rows, 10),
    Changed = NextState =/= State orelse length(NextRows) =/= length(Rows) orelse NextCursor =/= Cursor,
    ets:insert(Tid, {snapshot, {NextState, NextRows}}),
    case Changed of
        true -> dots_tui_ffi:wake(Parent);
        false -> ok
    end,
    timer:sleep(SleepMs),
    whisper_poll_loop(Parent, Tid, Prefix, NextCursor, NextRows, NextState, SleepMs).

poll_pages(_Prefix, Cursor, Rows, 0) -> {Cursor, Rows, <<"live">>};
poll_pages(Prefix, Cursor, Rows, PagesLeft) ->
    Base = case os:getenv("REEDS_URL") of
        false -> "http://localhost:7333";
        "" -> "http://localhost:7333";
        V -> V
    end,
    EncodedPrefix = uri_string:quote(Prefix),
    Url = Base ++ "/t/" ++ EncodedPrefix ++ "?since=" ++ integer_to_list(Cursor) ++ "&limit=500",
    case dots_proc_ffi:run(<<"curl">>, [<<"-fsS">>, <<"--max-time">>, <<"2">>, <<"--">>, unicode:characters_to_binary(Url)]) of
        {0, Body} ->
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
                            Ts = case maps:get(<<"ts">>, W, 0) of N when is_integer(N) -> N; _ -> 0 end,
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

fmt_err(Reason) -> unicode:characters_to_binary(io_lib:format("~p", [Reason])).
