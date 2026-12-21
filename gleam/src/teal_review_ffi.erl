-module(teal_review_ffi).
-export([start/0, stop/0, next_key/1, write/1, size/0, local_stamp/1, now_local/0, run/2, fetch_thumb/7, fetch_thumb_sync/6]).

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

%% Exit status and combined output of an executable on PATH (with Homebrew fallback); -1 when none.
run(Name, Args) ->
    case find_bin(unicode:characters_to_list(Name)) of
        false -> {-1, <<>>};
        Path ->
            Port = open_port({spawn_executable, Path},
                             [{args, [unicode:characters_to_list(A) || A <- Args]},
                              exit_status, stderr_to_stdout, binary, use_stdio]),
            collect(Port, <<>>)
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

collect(Port, Acc) ->
    receive
        {Port, {data, Data}} -> collect(Port, <<Acc/binary, Data/binary>>);
        {Port, {exit_status, Status}} -> {Status, Acc}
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
            spawn(fun() -> do_fetch_thumb(Parent, CacheKey, Id, Query, Dir, Cols, Rows, WantPng) end),
            nil
    end.

%% Fetch a YouTube thumbnail synchronously, returning {ok, VideoId} when cached or {error, nil}.
fetch_thumb_sync(KeyBin, IdBin, QueryBin, DirBin, Cols, Rows) ->
    CacheKey = unicode:characters_to_list(KeyBin),
    Id = unicode:characters_to_list(IdBin),
    Query = unicode:characters_to_list(QueryBin),
    Dir = unicode:characters_to_list(DirBin),
    do_fetch_thumb(none, CacheKey, Id, Query, Dir, Cols, Rows, false).

do_fetch_thumb(Parent, CacheKey, Id, Query, Dir, Cols, Rows, WantPng) ->
    case resolve_video_id(Id, Query) of
        "" -> {error, nil};
        VideoId ->
            TargetKey = case Id of
                "" -> VideoId;
                _ -> CacheKey
            end,
            RgbPath = filename:join(Dir, TargetKey ++ ".rgb"),
            PngPath = filename:join(Dir, TargetKey ++ ".png"),
            Already = case WantPng of
                true -> filelib:is_regular(PngPath);
                false -> filelib:is_regular(RgbPath)
            end,
            case Already of
                true -> {ok, unicode:characters_to_binary(VideoId)};
                false ->
                    ok = filelib:ensure_dir(filename:join(Dir, "x")),
                    Jpg = filename:join(Dir, TargetKey ++ ".jpg.tmp"),
                    Url = "https://i.ytimg.com/vi/" ++ VideoId ++ "/mqdefault.jpg",
                    Res = case run(<<"curl">>, [<<"-fsSL">>, <<"--max-time">>, <<"4">>, <<"-o">>, unicode:characters_to_binary(Jpg), unicode:characters_to_binary(Url)]) of
                        {0, _} ->
                            case convert_thumb(Parent, TargetKey, Jpg, Dir, Cols, Rows, WantPng) of
                                ok ->
                                    maybe_copy_key(Dir, TargetKey, CacheKey, WantPng),
                                    {ok, unicode:characters_to_binary(VideoId)};
                                error -> {error, nil}
                            end;
                        _ -> {error, nil}
                    end,
                    _ = file:delete(Jpg),
                    Res
            end
    end.

maybe_copy_key(_Dir, Same, Same, _WantPng) -> ok;
maybe_copy_key(Dir, SrcKey, DstKey, WantPng) ->
    Ext = case WantPng of true -> ".png"; false -> ".rgb" end,
    _ = file:copy(filename:join(Dir, SrcKey ++ Ext), filename:join(Dir, DstKey ++ Ext)),
    ok.

resolve_video_id(Id, _Query) when Id =/= "" -> Id;
resolve_video_id("", "") -> "";
resolve_video_id("", Query) ->
    case run(<<"yt-dlp">>, [<<"--quiet">>, <<"--no-warnings">>, <<"--flat-playlist">>, <<"--print">>, <<"id">>, unicode:characters_to_binary("ytsearch1:" ++ Query)]) of
        {0, Out} ->
            Lines = string:split(string:trim(unicode:characters_to_list(Out)), "\n", all),
            case Lines of
                [First | _] -> string:trim(First);
                _ -> ""
            end;
        _ -> ""
    end.

convert_thumb(Parent, CacheKey, Jpg, Dir, _Cols, _Rows, true) ->
    PngTmp = filename:join(Dir, CacheKey ++ ".png.tmp"),
    Png = filename:join(Dir, CacheKey ++ ".png"),
    case run(<<"ffmpeg">>, [<<"-loglevel">>, <<"error">>, <<"-y">>, <<"-i">>, unicode:characters_to_binary(Jpg), <<"-vf">>, <<"scale=320:180:flags=lanczos">>, unicode:characters_to_binary(PngTmp)]) of
        {0, _} ->
            _ = file:rename(PngTmp, Png),
            notify(Parent),
            ok;
        _ ->
            _ = file:delete(PngTmp),
            error
    end;
convert_thumb(Parent, CacheKey, Jpg, Dir, Cols, Rows, false) ->
    RgbTmp = filename:join(Dir, CacheKey ++ ".rgb.tmp"),
    Rgb = filename:join(Dir, CacheKey ++ ".rgb"),
    Scale = unicode:characters_to_binary(io_lib:format("scale=~B:~B:flags=area", [Cols, Rows * 2])),
    case run(<<"ffmpeg">>, [<<"-loglevel">>, <<"error">>, <<"-y">>, <<"-i">>, unicode:characters_to_binary(Jpg), <<"-vf">>, Scale, <<"-f">>, <<"rawvideo">>, <<"-pix_fmt">>, <<"rgb24">>, unicode:characters_to_binary(RgbTmp)]) of
        {0, _} ->
            _ = file:rename(RgbTmp, Rgb),
            notify(Parent),
            ok;
        _ ->
            _ = file:delete(RgbTmp),
            error
    end.

notify(none) -> ok;
notify(Parent) -> Parent ! {teal_key, <<"refresh">>}, ok.
