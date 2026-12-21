-module(panebar_ffi).
-export([halt/1, hold_lock/1, probe_lock/1, parallel_map/2]).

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
