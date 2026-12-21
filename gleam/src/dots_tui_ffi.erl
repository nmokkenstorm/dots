-module(dots_tui_ffi).
-export([with_raw/1, next_key/1, write/1, size/0, wake/1, sleep_ms/1, stdin_is_tty/0]).

%% Raw keys without curses: OTP 26+ can put a -noshell node's terminal in raw mode.
%% Traps exits so a linked helper crash still runs `after` and restores the terminal.
with_raw(Callback) ->
    case shell:start_interactive({noshell, raw}) of
        ok ->
            ok = io:setopts([binary, {encoding, unicode}]),
            OldTrap = process_flag(trap_exit, true),
            Parent = self(),
            Reader = spawn_link(fun() -> read_keys(Parent) end),
            write(<<"\e[?1049h\e[?25l">>),
            try
                Callback()
            after
                unlink(Reader),
                exit(Reader, kill),
                receive {'EXIT', Reader, _} -> ok after 0 -> ok end,
                process_flag(trap_exit, OldTrap),
                write(<<"\e[?25h\e[?1049l">>)
            end;
        _ ->
            io:put_chars(standard_error, <<"error: not a terminal\n">>),
            erlang:halt(1)
    end.

read_keys(Parent) ->
    case io:get_chars("", 1) of
        eof -> Parent ! {dots_key, <<"q">>};
        {error, _} -> Parent ! {dots_key, <<"q">>};
        Char -> Parent ! {dots_key, unicode:characters_to_binary(Char)}, read_keys(Parent)
    end.

%% Separate {dots_refresh} tag so background wakes never collide with escape sequences.
next_key(Timeout) ->
    receive
        {dots_refresh} -> <<"refresh">>;
        {'EXIT', _, _} -> <<"refresh">>;
        {dots_key, <<27>>} -> escape();
        {dots_key, Char} -> Char
    after Timeout -> <<>>
    end.

escape() ->
    receive
        {dots_key, <<"[">>} -> csi([]);
        {dots_key, <<"O">>} -> ss3();
        {dots_key, _} -> <<>>
    after 40 -> <<"esc">>
    end.

csi(Acc) ->
    receive
        {dots_key, <<C>>} when C >= 16#20, C =< 16#3F -> csi([C | Acc]);
        {dots_key, <<"A">>} when Acc =:= [] -> <<"up">>;
        {dots_key, <<"B">>} when Acc =:= [] -> <<"down">>;
        {dots_key, <<C>>} when C >= 16#40, C =< 16#7E -> <<>>;
        {dots_key, _} -> <<>>
    after 40 -> <<>>
    end.

ss3() ->
    receive
        {dots_key, <<"A">>} -> <<"up">>;
        {dots_key, <<"B">>} -> <<"down">>;
        {dots_key, _} -> <<>>
    after 40 -> <<>>
    end.

write(Data) -> io:put_chars(standard_io, Data), nil.

size() ->
    {case io:columns() of {ok, C} -> C; _ -> 80 end,
     case io:rows() of {ok, R} -> R; _ -> 24 end}.

wake(none) -> ok;
wake(Parent) -> Parent ! {dots_refresh}, ok.

sleep_ms(Ms) ->
    timer:sleep(Ms),
    nil.

stdin_is_tty() ->
    case io:columns() of
        {ok, _} -> true;
        _ -> false
    end.
