-module(train_ffi).
-behaviour(gen_event).
-export([
    install_signal_handler/1,
    run_step/1,
    start_heartbeat/1,
    init/1,
    handle_event/2,
    handle_call/2,
    handle_info/2,
    terminate/2,
    code_change/3
]).

touch(PathBin) ->
    Path = unicode:characters_to_list(PathBin),
    case filelib:ensure_dir(Path) of
        ok ->
            _ = file:write_file(Path, <<>>),
            nil;
        _ -> nil
    end.

%% Install SIGTERM/SIGHUP/SIGQUIT handler that kills active step process groups and runs OnInterrupt.
install_signal_handler(OnInterrupt) ->
    ensure_pgid_table(),
    lists:foreach(
        fun(Sig) -> try os:set_signal(Sig, handle) catch _:_ -> ok end end,
        [sigterm, sighup, sigquit]
    ),
    _ = gen_event:swap_handler(erl_signal_server, {?MODULE, swap}, {?MODULE, OnInterrupt}),
    nil.

ensure_pgid_table() ->
    case ets:whereis(train_active_pgids) of
        undefined -> ets:new(train_active_pgids, [named_table, public, set]);
        _ -> ok
    end.

init({OnInterrupt, _}) -> {ok, OnInterrupt};
init(OnInterrupt) -> {ok, OnInterrupt}.

handle_event(sigterm, OnInterrupt) ->
    abort_active_steps(OnInterrupt, 143),
    {ok, OnInterrupt};
handle_event(sighup, OnInterrupt) ->
    abort_active_steps(OnInterrupt, 129),
    {ok, OnInterrupt};
handle_event(sigquit, OnInterrupt) ->
    abort_active_steps(OnInterrupt, 131),
    {ok, OnInterrupt};
handle_event(_Event, State) ->
    {ok, State}.

handle_call(_Req, State) -> {ok, ok, State}.
handle_info(_Info, State) -> {ok, State}.
terminate(_Reason, _State) -> ok.
code_change(_Old, State, _Extra) -> {ok, State}.

abort_active_steps(OnInterrupt, ExitCode) ->
    case ets:whereis(train_active_pgids) of
        undefined -> ok;
        Tid ->
            lists:foreach(fun({Pid}) ->
                _ = os:cmd("kill -TERM -" ++ integer_to_list(Pid) ++ " 2>/dev/null"),
                _ = os:cmd("kill -TERM " ++ integer_to_list(Pid) ++ " 2>/dev/null")
            end, ets:tab2list(Tid))
    end,
    try OnInterrupt() catch _:_ -> ok end,
    erlang:halt(ExitCode).

%% Run a bash step command in its own process group, streaming output to stderr
%% while keeping a UTF-8-safe tail (last 10 lines, max 500 graphemes).
run_step(CmdBin) ->
    ensure_pgid_table(),
    Bash = case os:find_executable("bash") of false -> "/bin/bash"; P -> P end,
    {Exe, Args} = case os:find_executable("perl") of
        false -> {Bash, [<<"-c">>, CmdBin]};
        Perl -> {Perl, [<<"-e">>, <<"setpgrp(0,0); exec @ARGV">>, unicode:characters_to_binary(Bash), <<"-c">>, CmdBin]}
    end,
    Port = open_port({spawn_executable, Exe}, [{args, Args}, exit_status, stderr_to_stdout, binary]),
    OsPid = case erlang:port_info(Port, os_pid) of
        {os_pid, P0} -> ets:insert(train_active_pgids, {P0}), P0;
        _ -> undefined
    end,
    try
        collect_step(Port, <<>>)
    after
        case OsPid of
            undefined -> ok;
            P1 -> ets:delete(train_active_pgids, P1)
        end
    end.

collect_step(Port, Acc) ->
    receive
        {Port, {data, Chunk}} ->
            _ = io:put_chars(standard_error, Chunk),
            collect_step(Port, keep_tail_utf8(<<Acc/binary, Chunk/binary>>));
        {Port, {exit_status, Status}} ->
            {Status, safe_utf8_tail(Acc, 500)}
    end.

keep_tail_utf8(Bin) when byte_size(Bin) =< 8192 -> Bin;
keep_tail_utf8(Bin) ->
    Lines = binary:split(Bin, <<"\n">>, [global]),
    Kept = case length(Lines) > 12 of
        true -> lists:nthtail(length(Lines) - 12, Lines);
        false -> Lines
    end,
    iolist_to_binary(lists:join(<<"\n">>, Kept)).

safe_utf8_tail(Bin, MaxChars) ->
    Str = decode_utf8_lossy(Bin),
    Lines = string:split(Str, "\n", all),
    LastLines = case length(Lines) > 10 of
        true -> lists:nthtail(length(Lines) - 10, Lines);
        false -> Lines
    end,
    Joined = lists:flatten(lists:join("\n", LastLines)),
    Len = string:length(Joined),
    Trimmed = case Len > MaxChars of
        true -> string:slice(Joined, Len - MaxChars, MaxChars);
        false -> Joined
    end,
    unicode:characters_to_binary(Trimmed).

decode_utf8_lossy(Bin) ->
    case unicode:characters_to_list(Bin, utf8) of
        List when is_list(List) -> List;
        {incomplete, Good, _} -> Good;
        {error, Good, <<_, Rest/binary>>} -> Good ++ decode_utf8_lossy(Rest);
        {error, Good, <<>>} -> Good
    end.

start_heartbeat(DirBin) ->
    Path = <<DirBin/binary, "/heartbeat">>,
    spawn(fun() -> heartbeat_loop(Path) end),
    nil.

heartbeat_loop(Path) ->
    touch(Path),
    timer:sleep(15000),
    heartbeat_loop(Path).
