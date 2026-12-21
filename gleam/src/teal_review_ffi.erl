-module(teal_review_ffi).
-export([local_stamp/1, now_local/0, fetch_thumb/7, fetch_thumb_sync/6]).

local_stamp(Stamp) ->
    try
        Secs = calendar:rfc3339_to_system_time(unicode:characters_to_list(Stamp), [{unit, second}]),
        {ok, to_local_tuple(Secs)}
    catch _:_ -> {error, nil}
    end.

now_local() -> to_local_tuple(erlang:system_time(second)).

to_local_tuple(Secs) ->
    {{Y, Mo, D}, {H, Mi, _}} = calendar:system_time_to_local_time(Secs, second),
    {Secs, Y, Mo, D, H, Mi, calendar:day_of_the_week(Y, Mo, D)}.

fetch_thumb(KeyBin, IdBin, QueryBin, DirBin, Cols, Rows, WantPng) ->
    Key = {teal_thumb_fetched, KeyBin},
    case get(Key) of
        true -> nil;
        _ ->
            put(Key, true),
            Parent = self(),
            spawn(fun() ->
                _ = do_fetch(Parent, to_str(KeyBin), to_str(IdBin), to_str(QueryBin), to_str(DirBin), Cols, Rows, WantPng)
            end),
            nil
    end.

fetch_thumb_sync(KeyBin, IdBin, QueryBin, DirBin, Cols, Rows) ->
    do_fetch(none, to_str(KeyBin), to_str(IdBin), to_str(QueryBin), to_str(DirBin), Cols, Rows, both).

do_fetch(Parent, CacheKey, Id, Query, Dir, Cols, Rows, Mode) ->
    case resolve_video_id(Id, Query) of
        "" -> {error, nil};
        VideoId ->
            TargetKey = case Id of "" -> VideoId; _ -> CacheKey end,
            Ready = case has_cached(Dir, TargetKey, Mode) of
                true -> ok;
                false -> download_and_convert(TargetKey, VideoId, Dir, Cols, Rows, Mode)
            end,
            case Ready of
                ok ->
                    copy_key_atomic(Dir, TargetKey, CacheKey, Mode),
                    dots_tui_ffi:wake(Parent),
                    {ok, unicode:characters_to_binary(VideoId)};
                error -> {error, nil}
            end
    end.

mode_exts(true) -> [".png"];
mode_exts(false) -> [".rgb"];
mode_exts(both) -> [".rgb", ".png"].

has_cached(Dir, Key, Mode) ->
    lists:all(fun(Ext) -> filelib:is_regular(filename:join(Dir, Key ++ Ext)) end, mode_exts(Mode)).

download_and_convert(TargetKey, VideoId, Dir, Cols, Rows, Mode) ->
    ok = filelib:ensure_dir(filename:join(Dir, "x")),
    Nonce = tmp_nonce(),
    Jpg = filename:join(Dir, TargetKey ++ "." ++ Nonce ++ ".jpg.tmp"),
    Url = "https://i.ytimg.com/vi/" ++ VideoId ++ "/mqdefault.jpg",
    Res = case dots_proc_ffi:run(<<"curl">>, [<<"-fsSL">>, <<"--max-time">>, <<"4">>, <<"-o">>, to_bin(Jpg), to_bin(Url)]) of
        {0, _} -> convert_mode(TargetKey, Jpg, Dir, Cols, Rows, Nonce, Mode);
        _ -> error
    end,
    _ = file:delete(Jpg),
    Res.

convert_mode(Key, Jpg, Dir, Cols, Rows, Nonce, Mode) ->
    Results = [convert_ext(Key, Jpg, Dir, Cols, Rows, Nonce, Ext) || Ext <- mode_exts(Mode)],
    case lists:member(ok, Results) of true -> ok; false -> error end.

convert_ext(Key, Jpg, Dir, _Cols, _Rows, Nonce, ".png") ->
    ffmpeg_convert(Key, Jpg, Dir, Nonce, ".png", [<<"-vf">>, <<"scale=320:180:flags=lanczos">>]);
convert_ext(Key, Jpg, Dir, Cols, Rows, Nonce, ".rgb") ->
    Scale = to_bin(io_lib:format("scale=~B:~B:flags=area", [Cols, Rows * 2])),
    ffmpeg_convert(Key, Jpg, Dir, Nonce, ".rgb", [<<"-vf">>, Scale, <<"-f">>, <<"rawvideo">>, <<"-pix_fmt">>, <<"rgb24">>]).

ffmpeg_convert(Key, Jpg, Dir, Nonce, Ext, ExtraArgs) ->
    Tmp = filename:join(Dir, Key ++ "." ++ Nonce ++ Ext ++ ".tmp"),
    Dst = filename:join(Dir, Key ++ Ext),
    Args = [<<"-loglevel">>, <<"error">>, <<"-y">>, <<"-i">>, to_bin(Jpg)] ++ ExtraArgs ++ [to_bin(Tmp)],
    case dots_proc_ffi:run(<<"ffmpeg">>, Args) of
        {0, _} -> _ = file:rename(Tmp, Dst), ok;
        _ -> _ = file:delete(Tmp), error
    end.

copy_key_atomic(_Dir, Same, Same, _Mode) -> ok;
copy_key_atomic(Dir, SrcKey, DstKey, Mode) ->
    lists:foreach(fun(Ext) -> copy_ext_atomic(Dir, SrcKey, DstKey, Ext) end, mode_exts(Mode)).

copy_ext_atomic(Dir, SrcKey, DstKey, Ext) ->
    Src = filename:join(Dir, SrcKey ++ Ext),
    Dst = filename:join(Dir, DstKey ++ Ext),
    Tmp = filename:join(Dir, DstKey ++ "." ++ tmp_nonce() ++ Ext ++ ".tmp"),
    case file:copy(Src, Tmp) of
        {ok, _} -> _ = file:rename(Tmp, Dst), ok;
        _ -> _ = file:delete(Tmp), ok
    end.

tmp_nonce() -> os:getpid() ++ "." ++ integer_to_list(erlang:unique_integer([positive])).
to_str(Bin) -> unicode:characters_to_list(Bin).
to_bin(Str) -> unicode:characters_to_binary(Str).

resolve_video_id(Id, _Query) when Id =/= "" ->
    case valid_video_id(Id) of true -> Id; false -> "" end;
resolve_video_id("", "") -> "";
resolve_video_id("", Query) ->
    case dots_proc_ffi:run(<<"yt-dlp">>, [<<"--quiet">>, <<"--no-warnings">>, <<"--socket-timeout">>, <<"5">>, <<"--flat-playlist">>, <<"--print">>, <<"id">>, to_bin("ytsearch1:" ++ Query)]) of
        {0, Out} -> pick_valid_id(string:split(to_str(Out), "\n", all));
        _ -> ""
    end.

pick_valid_id([]) -> "";
pick_valid_id([Line | Rest]) ->
    Trimmed = string:trim(Line),
    case valid_video_id(Trimmed) of true -> Trimmed; false -> pick_valid_id(Rest) end.

valid_video_id(Id) -> length(Id) =:= 11 andalso lists:all(fun is_id_char/1, Id).

is_id_char(C) when (C >= $A andalso C =< $Z) orelse (C >= $a andalso C =< $z) orelse (C >= $0 andalso C =< $9) -> true;
is_id_char($_) -> true;
is_id_char($-) -> true;
is_id_char(_) -> false.
