-module(atproto_test_ffi).
-include_lib("kernel/include/file.hrl").
-export([file_mode/1]).

file_mode(PathBin) ->
    case file:read_file_info(unicode:characters_to_list(PathBin)) of
        {ok, #file_info{mode = Mode}} -> {ok, Mode band 8#777};
        {error, Reason} -> {error, unicode:characters_to_binary(io_lib:format("~p", [Reason]))}
    end.
