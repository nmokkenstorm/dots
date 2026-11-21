-module(researchmon_ffi).
-export([halt/1, connect/2, send/2, recv/2, close/1, monotonic_ms/0, now_seconds/0, run/2, hold_lock/1]).

halt(Status) -> erlang:halt(Status).

reason(Reason) -> unicode:characters_to_binary(io_lib:format("~p", [Reason])).

wrap(ok) -> {ok, nil};
wrap({ok, Value}) -> {ok, Value};
wrap({error, Reason}) -> {error, reason(Reason)}.

%% gen_tcp raises badarg instead of returning an error for a path past the
%% sun_path limit (104 bytes on macOS), so every socket call is guarded.
guarded(Call) ->
    try wrap(Call()) catch _:Reason -> {error, reason(Reason)} end.

connect(Path, Timeout) ->
    guarded(fun() -> gen_tcp:connect({local, unicode:characters_to_list(Path)}, 0,
                                     [binary, {active, false}, {packet, raw}], Timeout) end).

send(Socket, Data) -> wrap(gen_tcp:send(Socket, Data)).

recv(Socket, Timeout) -> wrap(gen_tcp:recv(Socket, 0, max(Timeout, 1))).

close(Socket) -> gen_tcp:close(Socket), nil.

monotonic_ms() -> erlang:monotonic_time(millisecond).

now_seconds() -> os:system_time(second).

%% Exit status of an executable found on PATH, or -1 when there is none.
run(Name, Args) ->
    case os:find_executable(unicode:characters_to_list(Name)) of
        false -> -1;
        Path ->
            Port = open_port({spawn_executable, Path},
                             [{args, [unicode:characters_to_list(A) || A <- Args]}, exit_status, stderr_to_stdout, binary]),
            collect(Port)
    end.

collect(Port) ->
    receive
        {Port, {data, _}} -> collect(Port);
        {Port, {exit_status, Status}} -> Status
    end.

%% A listening unix socket is the single-instance lock: it dies with the process, and a
%% leftover file from a killed daemon is told apart by nobody answering on it.
hold_lock(Path) ->
    case connect(Path, 500) of
        {ok, Probe} -> gen_tcp:close(Probe), {error, <<"already running">>};
        {error, _} ->
            _ = file:delete(Path),
            Local = {local, unicode:characters_to_list(Path)},
            guarded(fun() -> gen_tcp:listen(0, [binary, {active, false}, {ifaddr, Local}]) end)
    end.
