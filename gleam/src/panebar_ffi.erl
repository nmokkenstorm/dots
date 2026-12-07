-module(panebar_ffi).
-export([halt/1, run_output/2, run_status/2, hold_lock/1, probe_lock/1, parallel_map/2]).

halt(Status) -> erlang:halt(Status).

reason(Reason) -> unicode:characters_to_binary(io_lib:format("~p", [Reason])).

wrap(ok) -> {ok, nil};
wrap({ok, Value}) -> {ok, Value};
wrap({error, Reason}) -> {error, reason(Reason)}.

guarded(Call) ->
    try wrap(Call()) catch _:Reason -> {error, reason(Reason)} end.

connect(Path, Timeout) ->
    guarded(fun() -> gen_tcp:connect({local, unicode:characters_to_list(Path)}, 0,
                                     [binary, {active, false}, {packet, raw}], Timeout) end).

%% A listening unix socket is the single-instance lock: it dies with the process.
hold_lock(Path) ->
    case connect(Path, 500) of
        {ok, Probe} -> gen_tcp:close(Probe), {error, <<"already running">>};
        {error, _} ->
            _ = file:delete(Path),
            Local = {local, unicode:characters_to_list(Path)},
            guarded(fun() -> gen_tcp:listen(0, [binary, {active, false}, {ifaddr, Local}]) end)
    end.

probe_lock(Path) ->
    case connect(Path, 250) of
        {ok, Probe} -> gen_tcp:close(Probe), true;
        {error, _} -> false
    end.

%% Run an executable on PATH and capture stdout. Returns {ok, Stdout} on exit 0,
%% or {error, ExitStatus} otherwise (-1 if executable not found).
run_output(Name, Args) ->
    case os:find_executable(unicode:characters_to_list(Name)) of
        false -> {error, -1};
        Path ->
            Port = open_port({spawn_executable, Path},
                             [{args, [unicode:characters_to_list(A) || A <- Args]},
                              exit_status, binary]),
            collect_output(Port, [])
    end.

collect_output(Port, Acc) ->
    receive
        {Port, {data, Chunk}} -> collect_output(Port, [Chunk | Acc]);
        {Port, {exit_status, 0}} -> {ok, iolist_to_binary(lists:reverse(Acc))};
        {Port, {exit_status, Status}} -> {error, Status}
    end.

run_status(Name, Args) ->
    case run_output(Name, Args) of
        {ok, _} -> 0;
        {error, Status} -> Status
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
            receive
                {Ref, Result} -> Result
            end
        end,
        Refs
    ).
