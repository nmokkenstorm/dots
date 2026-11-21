-module(teal_review_ffi).
-export([start/0, stop/0, next_key/1, write/1, size/0, local_clock/1, run/2]).

%% Raw keys without curses: OTP 26+ can put a -noshell node's terminal in raw mode.
%% A reader process turns each character into a message, so waiting for a key can time out.
start() ->
    ok = shell:start_interactive({noshell, raw}),
    ok = io:setopts([binary, {encoding, unicode}]),
    Parent = self(),
    spawn_link(fun() -> read_keys(Parent) end),
    write(<<"\e[?1049h\e[?25l">>).

stop() -> write(<<"\e[?25h\e[?1049l">>).

read_keys(Parent) ->
    case io:get_chars("", 1) of
        eof -> Parent ! {teal_key, <<"q">>};
        {error, _} -> Parent ! {teal_key, <<"q">>};
        Char -> Parent ! {teal_key, unicode:characters_to_binary(Char)}, read_keys(Parent)
    end.

%% "up", "down", "esc", one character, or <<>> when Timeout passes with no key.
%% A lone Esc is told apart from an arrow's escape sequence by the 40ms that follow it.
next_key(Timeout) ->
    receive
        {teal_key, <<27>>} -> escape();
        {teal_key, Char} -> Char
    after Timeout -> <<>>
    end.

escape() ->
    receive
        {teal_key, <<"[">>} ->
            receive
                {teal_key, <<"A">>} -> <<"up">>;
                {teal_key, <<"B">>} -> <<"down">>;
                {teal_key, _} -> <<>>
            after 40 -> <<>>
            end;
        {teal_key, _} -> <<"esc">>
    after 40 -> <<"esc">>
    end.

write(Data) -> io:put_chars(standard_io, Data), nil.

size() ->
    Columns = case io:columns() of {ok, C} -> C; _ -> 80 end,
    Rows = case io:rows() of {ok, R} -> R; _ -> 24 end,
    {Columns, Rows}.

local_clock(Stamp) ->
    try
        Millis = calendar:rfc3339_to_system_time(unicode:characters_to_list(Stamp), [{unit, millisecond}]),
        {_, {H, M, _}} = calendar:system_time_to_local_time(Millis, millisecond),
        unicode:characters_to_binary(io_lib:format("~2..0B:~2..0B", [H, M]))
    catch _:_ -> <<"--:--">>
    end.

%% Exit status and combined output of an executable on PATH; -1 when there is none.
run(Name, Args) ->
    case os:find_executable(unicode:characters_to_list(Name)) of
        false -> {-1, <<>>};
        Path ->
            Port = open_port({spawn_executable, Path},
                             [{args, [unicode:characters_to_list(A) || A <- Args]},
                              exit_status, stderr_to_stdout, binary, use_stdio]),
            collect(Port, <<>>)
    end.

collect(Port, Acc) ->
    receive
        {Port, {data, Data}} -> collect(Port, <<Acc/binary, Data/binary>>);
        {Port, {exit_status, Status}} -> {Status, Acc}
    end.
