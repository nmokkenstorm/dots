-module(dots_atproto_ffi).
-export([write_secret_atomic/2, build_record_body/4]).

%% Atomically write a secret file with 0600 permissions set before any secret bytes hit disk.
write_secret_atomic(PathBin, ContentBin) ->
    Path = unicode:characters_to_list(PathBin),
    Tmp =
        Path ++ ".tmp." ++ os:getpid() ++ "." ++
            integer_to_list(erlang:unique_integer([positive])),
    case filelib:ensure_dir(Path) of
        ok ->
            case file:open(Tmp, [write, binary, exclusive]) of
                {ok, Fd} ->
                    case write_chmod_and_close(Fd, Tmp, ContentBin) of
                        ok ->
                            case file:rename(Tmp, Path) of
                                ok -> {ok, nil};
                                {error, Reason} ->
                                    _ = file:delete(Tmp),
                                    {error, fmt(Reason)}
                            end;
                        {error, Reason} ->
                            _ = file:delete(Tmp),
                            {error, fmt(Reason)}
                    end;
                {error, Reason} ->
                    {error, fmt(Reason)}
            end;
        {error, Reason} ->
            {error, fmt(Reason)}
    end.

write_chmod_and_close(Fd, Tmp, ContentBin) ->
    try
        ok = file:change_mode(Tmp, 8#0600),
        ok = file:write(Fd, ContentBin),
        ok = file:sync(Fd),
        ok = file:close(Fd),
        ok
    catch _:{badmatch, {error, Reason}} ->
        _ = file:close(Fd),
        {error, Reason}
    end.

%% Assemble {"repo": Did, "collection": Collection, ["rkey": Rkey,] "validate": false, "record": <decoded JSON>}.
build_record_body(DidBin, CollectionBin, RkeyOpt, RecordJsonBin) ->
    try
        Record = json:decode(RecordJsonBin),
        Body0 = #{
            <<"repo">> => DidBin,
            <<"collection">> => CollectionBin,
            <<"validate">> => false,
            <<"record">> => Record
        },
        Body = case RkeyOpt of
            none -> Body0;
            {some, RkeyBin} -> Body0#{<<"rkey">> => RkeyBin}
        end,
        {ok, iolist_to_binary(json:encode(Body))}
    catch _:Reason ->
        {error, fmt(Reason)}
    end.

fmt(Term) ->
    unicode:characters_to_binary(io_lib:format("~p", [Term])).
