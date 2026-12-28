-module(dots_proc_ffi).
-include_lib("kernel/include/file.hrl").
-export([
    run/2,
    run_output/2,
    run_status/2,
    run_status_timeout/3,
    spawn_detached/2,
    with_lock/2,
    hold_lock/1,
    probe_lock/1,
    parallel_map/2,
    mtime/1,
    pid/0,
    halt/1,
    read_stdin/0,
    write_stdout/1,
    atomic_write/2,
    format_fixed/2,
    extract_json_object/2,
    json_update_list/3,
    json_set_record_origin/2,
    json_extract_record/1,
    merge_claude_settings/3
]).

pid() -> unicode:characters_to_binary(os:getpid()).

halt(Status) -> erlang:halt(Status).

read_stdin() ->
    _ = io:setopts(standard_io, [binary, {encoding, unicode}]),
    read_stdin_acc([]).

read_stdin_acc(Acc) ->
    case io:get_chars(standard_io, "", 8192) of
        eof -> iolist_to_binary(lists:reverse(Acc));
        {error, _} -> iolist_to_binary(lists:reverse(Acc));
        Chunk -> read_stdin_acc([Chunk | Acc])
    end.

write_stdout(Bin) ->
    _ = io:setopts(standard_io, [{encoding, unicode}]),
    io:put_chars(standard_io, Bin),
    nil.

atomic_write(PathBin, ContentBin) ->
    Path = unicode:characters_to_list(PathBin),
    case filelib:ensure_dir(Path) of
        ok ->
            Nonce = os:getpid() ++ "." ++ integer_to_list(erlang:unique_integer([positive])),
            Tmp = Path ++ "." ++ Nonce ++ ".tmp",
            case file:write_file(Tmp, ContentBin) of
                ok ->
                    case file:rename(Tmp, Path) of
                        ok -> {ok, nil};
                        {error, Reason} ->
                            _ = file:delete(Tmp),
                            {error, fmt_err(Reason)}
                    end;
                {error, Reason} ->
                    _ = file:delete(Tmp),
                    {error, fmt_err(Reason)}
            end;
        {error, Reason} ->
            {error, fmt_err(Reason)}
    end.

format_fixed(Value, Decimals) ->
    Fmt = "~." ++ integer_to_list(Decimals) ++ "f",
    unicode:characters_to_binary(io_lib:format(Fmt, [float(Value)])).

extract_json_object(RawBin, KeyBin) ->
    try
        case json:decode(RawBin) of
            Map when is_map(Map) ->
                case maps:get(KeyBin, Map, undefined) of
                    Sub when is_map(Sub), map_size(Sub) > 0 ->
                        {ok, iolist_to_binary(json:encode(Sub))};
                    _ -> {error, nil}
                end;
            _ -> {error, nil}
        end
    catch _:_ -> {error, nil}
    end.

%% Run an executable on PATH (with Homebrew fallback), merging stderr into stdout.
%% Enforces a total deadline (not per-chunk) and terminates the OS process on timeout.
run(Name, Args) ->
    exec(Name, Args, [exit_status, stderr_to_stdout, binary, use_stdio], 15000).

%% Run an executable and capture stdout (stderr merged only in run_status so hooks stay quiet).
run_output(Name, Args) ->
    case exec(Name, Args, [exit_status, binary], 15000) of
        {0, Out} -> {ok, Out};
        {Status, _} -> {error, Status}
    end.

run_status(Name, Args) ->
    run_status_timeout(Name, Args, 15000).

run_status_timeout(Name, Args, TimeoutMs) ->
    case exec(Name, Args, [exit_status, stderr_to_stdout, binary, use_stdio], TimeoutMs) of
        {Status, _} -> Status
    end.

exec(Name, Args, Opts, TimeoutMs) ->
    case find_bin(unicode:characters_to_list(Name)) of
        false -> {-1, <<>>};
        Path ->
            Port = open_port({spawn_executable, Path}, [{args, Args} | Opts]),
            Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
            collect(Port, [], Deadline)
    end.

find_bin(Name) ->
    case os:find_executable(Name) of
        false ->
            Candidates = ["/opt/homebrew/bin/" ++ Name, "/usr/local/bin/" ++ Name],
            case lists:dropwhile(fun(P) -> not filelib:is_regular(P) end, Candidates) of
                [Found | _] -> Found;
                [] -> false
            end;
        Path -> Path
    end.

collect(Port, Acc, Deadline) ->
    Remaining = max(0, Deadline - erlang:monotonic_time(millisecond)),
    receive
        {Port, {data, Chunk}} -> collect(Port, [Chunk | Acc], Deadline);
        {Port, {exit_status, Status}} -> {Status, iolist_to_binary(lists:reverse(Acc))}
    after Remaining ->
        kill_and_close(Port),
        flush_port(Port),
        {-1, iolist_to_binary(lists:reverse(Acc))}
    end.

kill_and_close(Port) ->
    case erlang:port_info(Port, os_pid) of
        {os_pid, OsPid} ->
            _ = os:cmd("kill -TERM " ++ integer_to_list(OsPid) ++ " 2>/dev/null"),
            ok;
        _ -> ok
    end,
    try port_close(Port) catch _:_ -> ok end.

flush_port(Port) ->
    receive
        {Port, _} -> flush_port(Port)
    after 0 -> ok
    end.

fmt_err(Reason) ->
    unicode:characters_to_binary(io_lib:format("~p", [Reason])).

%% Spawn a GUI/detached command in its own Erlang process so the caller never leaks a port or mailbox data.
spawn_detached(Name, Args) ->
    case find_bin(unicode:characters_to_list(Name)) of
        false -> {error, <<"not found">>};
        Path ->
            _ = spawn(fun() ->
                Port = open_port({spawn_executable, Path}, [{args, Args}, exit_status, stderr_to_stdout, binary]),
                drain_until_exit(Port)
            end),
            {ok, nil}
    end.

drain_until_exit(Port) ->
    receive
        {Port, {data, _}} -> drain_until_exit(Port);
        {Port, {exit_status, _}} -> ok
    end.

%% Atomic mkdir lock with retry cap and TOCTOU-safe stale reclaim.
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
            case file:read_file_info(LockDir, [{time, posix}]) of
                {ok, #file_info{mtime = T}} when Attempts > 5 ->
                    case erlang:system_time(second) - T > 30 of
                        true ->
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

%% Update a JSON object's string-list field (e.g. "allow"/"deny" in teal-now config.json), preserving all other keys.
json_update_list(RawBin, KeyBin, AddItems) ->
    Base = try
        case json:decode(RawBin) of
            M when is_map(M) -> M;
            _ -> #{}
        end
    catch _:_ -> #{}
    end,
    Existing = case maps:get(KeyBin, Base, []) of
        L when is_list(L) -> L;
        _ -> []
    end,
    Updated = lists:foldl(fun(Item, Acc) ->
        case Item =/= <<>> andalso not lists:member(Item, Acc) of
            true -> Acc ++ [Item];
            false -> Acc
        end
    end, Existing, AddItems),
    iolist_to_binary([json:encode(Base#{KeyBin => Updated}), <<"\n">>]).

%% Attach record.originUri to a held row JSON line unless a non-empty originUri is already set.
json_set_record_origin(RowBin, UrlBin) ->
    try
        Row = json:decode(RowBin),
        Rec = maps:get(<<"record">>, Row, #{}),
        Existing = maps:get(<<"originUri">>, Rec, <<>>),
        case is_binary(Existing) andalso string:trim(Existing) =/= <<>> of
            true -> {error, nil};
            false ->
                Updated = Row#{<<"record">> => Rec#{<<"originUri">> => UrlBin}},
                {ok, iolist_to_binary(json:encode(Updated))}
        end
    catch _:_ -> {error, nil}
    end.

%% Extract the serialized "record" sub-object from a held row JSON line.
json_extract_record(RowBin) ->
    extract_json_object(RowBin, <<"record">>).

mtime(PathBin) ->
    case file:read_file_info(unicode:characters_to_list(PathBin), [{time, posix}]) of
        {ok, #file_info{mtime = Mtime}} -> {ok, Mtime};
        _ -> {error, nil}
    end.

%% Evaluate Fun concurrently for each element, preserving input order.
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

%% A listening unix socket is a single-instance daemon lock: it dies with the process.
%% Guard the probe-delete-bind sequence with an atomic mkdir lock to avoid TOCTOU races.
hold_lock(PathBin) ->
    Path = unicode:characters_to_list(PathBin),
    InitLock = Path ++ ".init.lock",
    case filelib:ensure_dir(Path) of
        ok ->
            case acquire_lock(InitLock, 0) of
                ok ->
                    try
                        hold_lock_inner(PathBin, Path)
                    after
                        _ = file:del_dir(InitLock)
                    end;
                {error, Reason} -> {error, Reason}
            end;
        {error, Reason} ->
            {error, fmt_err(Reason)}
    end.

hold_lock_inner(PathBin, Path) ->
    case connect_unix(PathBin, 500) of
        {ok, Probe} ->
            gen_tcp:close(Probe),
            {error, <<"already running">>};
        {error, _} ->
            _ = file:delete(Path),
            try
                case gen_tcp:listen(0, [binary, {active, false}, {ifaddr, {local, Path}}]) of
                    {ok, Sock} -> {ok, Sock};
                    {error, Reason} -> {error, fmt_err(Reason)}
                end
            catch _:CatchReason ->
                {error, fmt_err(CatchReason)}
            end
    end.

probe_lock(PathBin) ->
    case connect_unix(PathBin, 250) of
        {ok, Probe} ->
            gen_tcp:close(Probe),
            true;
        {error, _} ->
            false
    end.

connect_unix(PathBin, Timeout) ->
    try
        gen_tcp:connect(
            {local, unicode:characters_to_list(PathBin)},
            0,
            [binary, {active, false}, {packet, raw}],
            Timeout
        )
    catch _:_ ->
        {error, failed}
    end.

%% Idempotently merge default env keys and hook entries into Claude settings.json,
%% preserving all unrelated settings and formatting with 2-space indentation.
merge_claude_settings(RawBin, EnvDefaultsBin, HookSpecsBin) ->
    try
        Root0 = decode_map(RawBin),
        EnvDefaults = decode_map(EnvDefaultsBin),
        HookSpecs = json:decode(HookSpecsBin),
        {Env1, EnvChanged} = merge_env_defaults(maps:get(<<"env">>, Root0, #{}), EnvDefaults),
        {Hooks1, HooksChanged} = merge_hook_specs(maps:get(<<"hooks">>, Root0, #{}), HookSpecs),
        case EnvChanged orelse HooksChanged of
            false -> {ok, {error, nil}};
            true ->
                Root1 = Root0#{<<"env">> => Env1, <<"hooks">> => Hooks1},
                Formatted = iolist_to_binary([encode_pretty(Root1, 0), <<"\n">>]),
                {ok, {ok, Formatted}}
        end
    catch _:Reason ->
        {error, fmt_err(Reason)}
    end.

decode_map(Bin) ->
    case json:decode(Bin) of
        M when is_map(M) -> M;
        _ -> erlang:error(expected_json_object)
    end.

merge_env_defaults(Env0, Defaults) when is_map(Env0) ->
    maps:fold(fun(K, V, {Acc, Changed}) ->
        case maps:is_key(K, Acc) of
            true -> {Acc, Changed};
            false -> {Acc#{K => V}, true}
        end
    end, {Env0, false}, Defaults);
merge_env_defaults(Other, _Defaults) ->
    {Other, false}.

merge_hook_specs(Hooks0, Specs) when is_map(Hooks0), is_list(Specs) ->
    lists:foldl(fun(Spec, {Acc, Changed}) ->
        Event = maps:get(<<"event">>, Spec),
        Marker = maps:get(<<"marker">>, Spec),
        Entry = maps:get(<<"entry">>, Spec),
        Groups0 = maps:get(Event, Acc, []),
        case is_list(Groups0) andalso not has_hook_marker(Groups0, Marker) of
            true -> {Acc#{Event => Groups0 ++ [Entry]}, true};
            false -> {Acc, Changed}
        end
    end, {Hooks0, false}, Specs);
merge_hook_specs(Other, _Specs) ->
    {Other, false}.

has_hook_marker(Groups, Marker) ->
    lists:any(fun(Group) ->
        is_map(Group) andalso lists:any(fun(Hook) ->
            is_map(Hook) andalso
                case maps:get(<<"command">>, Hook, <<>>) of
                    Cmd when is_binary(Cmd) -> binary:match(Cmd, Marker) =/= nomatch;
                    _ -> false
                end
        end, maps:get(<<"hooks">>, Group, []))
    end, Groups).

encode_pretty(Map, Indent) when is_map(Map) ->
    case maps:size(Map) of
        0 -> <<"{}">>;
        _ ->
            Next = Indent + 2,
            Pad = indent_spaces(Next),
            ClosePad = indent_spaces(Indent),
            Keys = lists:sort(maps:keys(Map)),
            Pairs = lists:map(fun(K) ->
                [Pad, json:encode(K), <<": ">>, encode_pretty(maps:get(K, Map), Next)]
            end, Keys),
            [<<"{\n">>, lists:join(<<",\n">>, Pairs), <<"\n">>, ClosePad, <<"}">>]
    end;
encode_pretty(List, Indent) when is_list(List) ->
    case List of
        [] -> <<"[]">>;
        _ ->
            Next = Indent + 2,
            Pad = indent_spaces(Next),
            ClosePad = indent_spaces(Indent),
            Items = lists:map(fun(Item) ->
                [Pad, encode_pretty(Item, Next)]
            end, List),
            [<<"[\n">>, lists:join(<<",\n">>, Items), <<"\n">>, ClosePad, <<"]">>]
    end;
encode_pretty(Scalar, _Indent) ->
    json:encode(Scalar).

indent_spaces(N) ->
    binary:copy(<<" ">>, N).
