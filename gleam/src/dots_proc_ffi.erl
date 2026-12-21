-module(dots_proc_ffi).
-export([run/2, run_output/2, run_status/2, pid/0]).

pid() -> unicode:characters_to_binary(os:getpid()).

%% Run an executable on PATH (with Homebrew fallback), merging stderr into stdout.
%% Returns {ExitStatus, Output} (-1 on missing binary or timeout).
run(Name, Args) ->
    exec(Name, Args, [exit_status, stderr_to_stdout, binary, use_stdio], 15000).

%% Run an executable and capture stdout. Returns {ok, Stdout} on exit 0, or {error, Status}.
run_output(Name, Args) ->
    case exec(Name, Args, [exit_status, binary], 15000) of
        {0, Out} -> {ok, Out};
        {Status, _} -> {error, Status}
    end.

run_status(Name, Args) ->
    case run_output(Name, Args) of
        {ok, _} -> 0;
        {error, Status} -> Status
    end.

exec(Name, Args, Opts, Timeout) ->
    case find_bin(unicode:characters_to_list(Name)) of
        false -> {-1, <<>>};
        Path ->
            Port = open_port({spawn_executable, Path},
                             [{args, [unicode:characters_to_list(A) || A <- Args]} | Opts]),
            collect(Port, [], Timeout)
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

collect(Port, Acc, Timeout) ->
    receive
        {Port, {data, Chunk}} -> collect(Port, [Chunk | Acc], Timeout);
        {Port, {exit_status, Status}} -> {Status, iolist_to_binary(lists:reverse(Acc))}
    after Timeout ->
        try port_close(Port) catch _:_ -> ok end,
        {-1, iolist_to_binary(lists:reverse(Acc))}
    end.
