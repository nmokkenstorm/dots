-module(dots_time_ffi).
-export([now_sec/0, local_stamp/1, now_local/0, format_hms_ms/1, today_iso/0, now_hms/0]).

now_sec() ->
    erlang:system_time(second).

local_stamp(Stamp) ->
    try
        Secs = calendar:rfc3339_to_system_time(
            unicode:characters_to_list(Stamp),
            [{unit, second}]
        ),
        {ok, to_local_tuple(Secs)}
    catch _:_ ->
        {error, nil}
    end.

now_local() ->
    to_local_tuple(erlang:system_time(second)).

to_local_tuple(Secs) ->
    {{Y, Mo, D}, {H, Mi, _}} = calendar:system_time_to_local_time(Secs, second),
    {Secs, Y, Mo, D, H, Mi, calendar:day_of_the_week(Y, Mo, D)}.

format_hms_ms(Ms) ->
    Secs = Ms div 1000,
    {_, {H, M, S}} = calendar:system_time_to_local_time(Secs, second),
    unicode:characters_to_binary(io_lib:format("~2..0B:~2..0B:~2..0B", [H, M, S])).

today_iso() ->
    {{Y, M, D}, _} = calendar:local_time(),
    unicode:characters_to_binary(io_lib:format("~4..0B-~2..0B-~2..0B", [Y, M, D])).

now_hms() ->
    {_, {H, M, S}} = calendar:local_time(),
    unicode:characters_to_binary(io_lib:format("~2..0B:~2..0B:~2..0B", [H, M, S])).
