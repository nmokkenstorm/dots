-module(teal_review_ffi).
-export([
    with_raw/1,
    next_key/1,
    write/1,
    size/0,
    pid/0,
    local_stamp/1,
    now_local/0,
    run/2,
    fetch_thumb/7,
    fetch_thumb_sync/6
]).

%% Raw keys without curses: OTP 26+ can put a -noshell node's terminal in raw mode.
%% Always restores cursor and exits alternate screen even if Callback crashes.
with_raw(Callback) ->
    ok = shell:start_interactive({noshell, raw}),
    ok = io:setopts([binary, {encoding, unicode}]),
    Parent = self(),
    Reader = spawn_link(fun() -> read_keys(Parent) end),
    write(<<"\e[?1049h\e[?25l">>),
    try
        Callback()
    after
        unlink(Reader),
        exit(Reader, kill),
        write(<<"\e[?25h\e[?1049l">>)
    end.

read_keys(Parent) ->
    case io:get_chars("", 1) of
        eof -> Parent ! {teal_key, <<"q">>};
        {error, _} -> Parent ! {teal_key, <<"q">>};
        Char -> Parent ! {teal_key, unicode:characters_to_binary(Char)}, read_keys(Parent)
    end.

%% "up", "down", "esc", "refresh", one character, or <<>> when Timeout passes with no key.
%% Uses a separate {teal_refresh} tag so background wakes never collide with escape sequences.
next_key(Timeout) ->
    receive
        {teal_refresh} -> <<"refresh">>;
        {teal_key, <<27>>} -> escape();
        {teal_key, Char} -> Char
    after Timeout -> <<>>
    end.

escape() ->
    receive
        {teal_key, <<"[">>} -> csi([]);
        {teal_key, <<"O">>} -> ss3();
        {teal_key, _} -> <<>>
    after 40 -> <<"esc">>
    end.

%% Consume a full CSI sequence (params/intermediates 0x20..0x3F, final byte 0x40..0x7E)
%% so trailing bytes from PageUp/Fn/mouse reports never leak as review commands.
csi(Acc) ->
    receive
        {teal_key, <<C>>} when C >= 16#20, C =< 16#3F -> csi([C | Acc]);
        {teal_key, <<"A">>} when Acc =:= [] -> <<"up">>;
        {teal_key, <<"B">>} when Acc =:= [] -> <<"down">>;
        {teal_key, <<C>>} when C >= 16#40, C =< 16#7E -> <<>>;
        {teal_key, _} -> <<>>
    after 40 -> <<>>
    end.

ss3() ->
    receive
        {teal_key, <<"A">>} -> <<"up">>;
        {teal_key, <<"B">>} -> <<"down">>;
        {teal_key, _} -> <<>>
    after 40 -> <<>>
    end.

write(Data) -> io:put_chars(standard_io, Data), nil.

size() ->
    Columns = case io:columns() of {ok, C} -> C; _ -> 80 end,
    Rows = case io:rows() of {ok, R} -> R; _ -> 24 end,
    {Columns, Rows}.

pid() -> unicode:characters_to_binary(os:getpid()).

local_stamp(Stamp) ->
    try
        Secs = calendar:rfc3339_to_system_time(unicode:characters_to_list(Stamp), [{unit, second}]),
        {ok, to_local_tuple(Secs)}
    catch _:_ -> {error, nil}
    end.

now_local() ->
    to_local_tuple(erlang:system_time(second)).

to_local_tuple(Secs) ->
    {{Y, Mo, D}, {H, Mi, _}} = calendar:system_time_to_local_time(Secs, second),
    Dow = calendar:day_of_the_week(Y, Mo, D),
    {Secs, Y, Mo, D, H, Mi, Dow}.

%% Exit status and combined output of an executable on PATH (with Homebrew fallback); -1 on missing/timeout.
run(Name, Args) ->
    case find_bin(unicode:characters_to_list(Name)) of
        false -> {-1, <<>>};
        Path ->
            Port = open_port({spawn_executable, Path},
                             [{args, [unicode:characters_to_list(A) || A <- Args]},
                              exit_status, stderr_to_stdout, binary, use_stdio]),
            collect(Port, <<>>, 15000)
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
        {Port, {data, Data}} -> collect(Port, <<Acc/binary, Data/binary>>, Timeout);
        {Port, {exit_status, Status}} -> {Status, Acc}
    after Timeout ->
        try port_close(Port) catch _:_ -> ok end,
        {-1, Acc}
    end.

%% Fetch a YouTube thumbnail in the background once per cache key per session, then wake the UI.
fetch_thumb(KeyBin, IdBin, QueryBin, DirBin, Cols, Rows, WantPng) ->
    Key = {teal_thumb_fetched, KeyBin},
    case get(Key) of
        true -> nil;
        _ ->
            put(Key, true),
            Parent = self(),
            CacheKey = unicode:characters_to_list(KeyBin),
            Id = unicode:characters_to_list(IdBin),
            Query = unicode:characters_to_list(QueryBin),
            Dir = unicode:characters_to_list(DirBin),
            spawn(fun() ->
                _ = do_fetch_thumb(Parent, CacheKey, Id, Query, Dir, Cols, Rows, WantPng)
            end),
            nil
    end.

%% Fetch a YouTube thumbnail synchronously (building both rgb and png), returning {ok, VideoId} or {error, nil}.
fetch_thumb_sync(KeyBin, IdBin, QueryBin, DirBin, Cols, Rows) ->
    CacheKey = unicode:characters_to_list(KeyBin),
    Id = unicode:characters_to_list(IdBin),
    Query = unicode:characters_to_list(QueryBin),
    Dir = unicode:characters_to_list(DirBin),
    do_fetch_thumb(none, CacheKey, Id, Query, Dir, Cols, Rows, both).

do_fetch_thumb(Parent, CacheKey, Id, Query, Dir, Cols, Rows, Mode) ->
    case resolve_video_id(Id, Query) of
        "" -> {error, nil};
        VideoId ->
            TargetKey = case Id of
                "" -> VideoId;
                _ -> CacheKey
            end,
            Already = has_cached(Dir, TargetKey, Mode),
            Ready = case Already of
                true -> ok;
                false -> download_and_convert(TargetKey, VideoId, Dir, Cols, Rows, Mode)
            end,
            case Ready of
                ok ->
                    copy_key_atomic(Dir, TargetKey, CacheKey, Mode),
                    notify(Parent),
                    {ok, unicode:characters_to_binary(VideoId)};
                error -> {error, nil}
            end
    end.

has_cached(Dir, Key, true) -> filelib:is_regular(filename:join(Dir, Key ++ ".png"));
has_cached(Dir, Key, false) -> filelib:is_regular(filename:join(Dir, Key ++ ".rgb"));
has_cached(Dir, Key, both) ->
    filelib:is_regular(filename:join(Dir, Key ++ ".rgb"))
        andalso filelib:is_regular(filename:join(Dir, Key ++ ".png")).

download_and_convert(TargetKey, VideoId, Dir, Cols, Rows, Mode) ->
    ok = filelib:ensure_dir(filename:join(Dir, "x")),
    Nonce = tmp_nonce(),
    Jpg = filename:join(Dir, TargetKey ++ "." ++ Nonce ++ ".jpg.tmp"),
    Url = "https://i.ytimg.com/vi/" ++ VideoId ++ "/mqdefault.jpg",
    Res = case run(<<"curl">>, [<<"-fsSL">>, <<"--max-time">>, <<"4">>, <<"-o">>, unicode:characters_to_binary(Jpg), unicode:characters_to_binary(Url)]) of
        {0, _} -> convert_mode(TargetKey, Jpg, Dir, Cols, Rows, Nonce, Mode);
        _ -> error
    end,
    _ = file:delete(Jpg),
    Res.

convert_mode(Key, Jpg, Dir, _Cols, _Rows, Nonce, true) ->
    convert_png(Key, Jpg, Dir, Nonce);
convert_mode(Key, Jpg, Dir, Cols, Rows, Nonce, false) ->
    convert_rgb(Key, Jpg, Dir, Cols, Rows, Nonce);
convert_mode(Key, Jpg, Dir, Cols, Rows, Nonce, both) ->
    R1 = convert_rgb(Key, Jpg, Dir, Cols, Rows, Nonce),
    R2 = convert_png(Key, Jpg, Dir, Nonce),
    case {R1, R2} of
        {ok, _} -> ok;
        {_, ok} -> ok;
        _ -> error
    end.

convert_png(Key, Jpg, Dir, Nonce) ->
    PngTmp = filename:join(Dir, Key ++ "." ++ Nonce ++ ".png.tmp"),
    Png = filename:join(Dir, Key ++ ".png"),
    case run(<<"ffmpeg">>, [<<"-loglevel">>, <<"error">>, <<"-y">>, <<"-i">>, unicode:characters_to_binary(Jpg), <<"-vf">>, <<"scale=320:180:flags=lanczos">>, unicode:characters_to_binary(PngTmp)]) of
        {0, _} ->
            _ = file:rename(PngTmp, Png),
            ok;
        _ ->
            _ = file:delete(PngTmp),
            error
    end.

convert_rgb(Key, Jpg, Dir, Cols, Rows, Nonce) ->
    RgbTmp = filename:join(Dir, Key ++ "." ++ Nonce ++ ".rgb.tmp"),
    Rgb = filename:join(Dir, Key ++ ".rgb"),
    Scale = unicode:characters_to_binary(io_lib:format("scale=~B:~B:flags=area", [Cols, Rows * 2])),
    case run(<<"ffmpeg">>, [<<"-loglevel">>, <<"error">>, <<"-y">>, <<"-i">>, unicode:characters_to_binary(Jpg), <<"-vf">>, Scale, <<"-f">>, <<"rawvideo">>, <<"-pix_fmt">>, <<"rgb24">>, unicode:characters_to_binary(RgbTmp)]) of
        {0, _} ->
            _ = file:rename(RgbTmp, Rgb),
            ok;
        _ ->
            _ = file:delete(RgbTmp),
            error
    end.

copy_key_atomic(_Dir, Same, Same, _Mode) -> ok;
copy_key_atomic(Dir, SrcKey, DstKey, true) -> copy_ext_atomic(Dir, SrcKey, DstKey, ".png");
copy_key_atomic(Dir, SrcKey, DstKey, false) -> copy_ext_atomic(Dir, SrcKey, DstKey, ".rgb");
copy_key_atomic(Dir, SrcKey, DstKey, both) ->
    copy_ext_atomic(Dir, SrcKey, DstKey, ".rgb"),
    copy_ext_atomic(Dir, SrcKey, DstKey, ".png").

copy_ext_atomic(Dir, SrcKey, DstKey, Ext) ->
    Src = filename:join(Dir, SrcKey ++ Ext),
    Dst = filename:join(Dir, DstKey ++ Ext),
    Tmp = filename:join(Dir, DstKey ++ "." ++ tmp_nonce() ++ Ext ++ ".tmp"),
    case file:copy(Src, Tmp) of
        {ok, _} -> _ = file:rename(Tmp, Dst), ok;
        _ -> _ = file:delete(Tmp), ok
    end.

tmp_nonce() ->
    os:getpid() ++ "." ++ integer_to_list(erlang:unique_integer([positive])).

resolve_video_id(Id, _Query) when Id =/= "" ->
    case valid_video_id(Id) of
        true -> Id;
        false -> ""
    end;
resolve_video_id("", "") -> "";
resolve_video_id("", Query) ->
    case run(<<"yt-dlp">>, [<<"--quiet">>, <<"--no-warnings">>, <<"--socket-timeout">>, <<"5">>, <<"--flat-playlist">>, <<"--print">>, <<"id">>, unicode:characters_to_binary("ytsearch1:" ++ Query)]) of
        {0, Out} ->
            Lines = string:split(unicode:characters_to_list(Out), "\n", all),
            pick_valid_id(Lines);
        _ -> ""
    end.

pick_valid_id([]) -> "";
pick_valid_id([Line | Rest]) ->
    Trimmed = string:trim(Line),
    case valid_video_id(Trimmed) of
        true -> Trimmed;
        false -> pick_valid_id(Rest)
    end.

valid_video_id(Id) ->
    length(Id) =:= 11 andalso lists:all(fun is_id_char/1, Id).

is_id_char(C) when C >= $A, C =< $Z -> true;
is_id_char(C) when C >= $a, C =< $z -> true;
is_id_char(C) when C >= $0, C =< $9 -> true;
is_id_char($_) -> true;
is_id_char($-) -> true;
is_id_char(_) -> false.

notify(none) -> ok;
notify(Parent) -> Parent ! {teal_refresh}, ok.
