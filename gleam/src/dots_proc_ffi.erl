-module(dots_proc_ffi).
-export([
    run/2,
    run_output/2,
    run_status/2,
    run_status_timeout/3,
    pid/0,
    halt/1,
    read_stdin/0,
    write_stdout/1,
    today_iso/0,
    atomic_write/2,
    format_fixed/2,
    extract_json_object/2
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

today_iso() ->
    {{Y, M, D}, _} = calendar:local_time(),
    unicode:characters_to_binary(io_lib:format("~4..0B-~2..0B-~2..0B", [Y, M, D])).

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
            Port = open_port({spawn_executable, Path},
                             [{args, [unicode:characters_to_list(A) || A <- Args]} | Opts]),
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
