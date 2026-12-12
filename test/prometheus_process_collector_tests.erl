-module(prometheus_process_collector_tests).

-include_lib("eunit/include/eunit.hrl").

prometheus_format_test_() ->
    {foreach, fun prometheus_eunit_common:start/0, fun prometheus_eunit_common:stop/1, [
        fun test_process_collector/1
    ]}.

darwin_process_open_fds_test_() ->
    case os:type() of
        {unix, darwin} ->
            {"process_open_fds reports the current fd count after the fd table shrinks",
                fun test_darwin_process_open_fds_after_fd_table_shrinks/0};
        _ ->
            []
    end.

nif_reload_test_() ->
    {timeout, 30, fun test_nif_reload/0}.

%% Concurrent NIF calls from short-lived processes that GC and exit right away.
concurrent_get_process_info_test_() ->
    {timeout, 60, fun test_concurrent_get_process_info/0}.

test_process_collector(_) ->
    prometheus_registry:register_collector(prometheus_process_collector),
    Metrics = prometheus_text_format:format(),
    [
        ?_assertMatch({match, _}, re:run(Metrics, "process_open_fds [1-9]")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_max_fds [1-9]")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_start_time_seconds [0-9.]{10,}")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_uptime_seconds [0-9]")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_threads_total [1-9]")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_virtual_memory_bytes [1-9]")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_resident_memory_bytes [1-9]")),
        ?_assertMatch(
            {match, _}, re:run(Metrics, "process_cpu_seconds_total{kind=\"(utime|stime)\"} [0-9.]")
        ),
        ?_assertMatch({match, _}, re:run(Metrics, "process_max_resident_memory_bytes [1-9]")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_noio_pagefaults_total [0-9]")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_io_pagefaults_total [0-9]")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_swaps_total [0-9]")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_disk_reads_total [0-9]")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_disk_writes_total [0-9]")),
        ?_assertMatch({match, _}, re:run(Metrics, "process_signals_delivered_total [0-9]")),
        ?_assertMatch(
            {match, _}, re:run(Metrics, "process_voluntary_context_switches_total [0-9]")
        ),
        ?_assertMatch(
            {match, _}, re:run(Metrics, "process_involuntary_context_switches_total [0-9]")
        )
    ].

test_darwin_process_open_fds_after_fd_table_shrinks() ->
    Handles = open_dev_null_files(128),
    try
        OpenFdsWithHandles = process_open_fds(),
        ?assert(OpenFdsWithHandles >= 128)
    after
        [file:close(Handle) || Handle <- Handles]
    end,
    OpenFds = process_open_fds(),
    DevFdOpenFds = dev_fd_count(),
    ?assert(
        abs(OpenFds - DevFdOpenFds) =< 4,
        #{collector_open_fds => OpenFds, dev_fd_open_fds => DevFdOpenFds}
    ).

open_dev_null_files(Count) ->
    [
        begin
            {ok, Handle} = file:open("/dev/null", [read]),
            Handle
        end
     || _ <- lists:seq(1, Count)
    ].

process_open_fds() ->
    proplists:get_value(process_open_fds, prometheus_process_collector:get_process_info()).

%% /dev/fd lists only real descriptors, unlike lsof (cwd, txt, ...).
%% Listing it opens one more fd, hence the - 1.
dev_fd_count() ->
    {ok, Fds} = file:list_dir("/dev/fd"),
    length(Fds) - 1.

%% Runs in a peer so the reload does not replace the cover-compiled module.
test_nif_reload() ->
    Mod = prometheus_process_collector,
    {ok, Peer, _Node} = peer:start_link(#{
        connection => standard_io, args => ["-pa" | code:get_path()]
    }),
    try
        ?assertMatch([{process_open_fds, _} | _], peer:call(Peer, Mod, get_process_info, [])),
        %% Loading new code while the NIF is loaded goes through its upgrade callback.
        [
            begin
                _ = peer:call(Peer, code, purge, [Mod]),
                ?assertEqual({module, Mod}, peer:call(Peer, code, load_file, [Mod])),
                ?assertMatch(
                    [{process_open_fds, _} | _], peer:call(Peer, Mod, get_process_info, [])
                )
            end
         || _ <- [1, 2]
        ]
    after
        peer:stop(Peer)
    end.

test_concurrent_get_process_info() ->
    Deadline = erlang:monotonic_time(millisecond) + 5000,
    Parent = self(),
    Loopers = max(4, erlang:system_info(schedulers_online)),
    Pids = [
        spawn_link(fun() -> Parent ! {self(), loop(Deadline, 0)} end)
     || _ <- lists:seq(1, Loopers)
    ],
    Calls = lists:sum([wait_for(Pid) || Pid <- Pids]),
    ?assert(Calls > 0).

wait_for(Pid) ->
    receive
        {Pid, N} -> N
    end.

loop(Deadline, N) ->
    case erlang:monotonic_time(millisecond) < Deadline of
        false ->
            N;
        true ->
            {Pid, Ref} = spawn_monitor(fun worker/0),
            receive
                {'DOWN', Ref, process, Pid, normal} -> loop(Deadline, N + 1);
                {'DOWN', Ref, process, Pid, Reason} -> error({worker_failed, Reason})
            end
    end.

worker() ->
    Info = prometheus_process_collector:get_process_info(),
    _ = [{I, [I]} || I <- lists:seq(1, 2000)],
    erlang:garbage_collect(),
    Expected = lists:sort([
        process_open_fds,
        process_max_fds,
        process_start_time_seconds,
        process_uptime_seconds,
        process_threads_total,
        process_virtual_memory_bytes,
        process_resident_memory_bytes,
        process_utime_seconds,
        process_stime_seconds,
        process_max_resident_memory_bytes,
        process_noio_pagefaults_total,
        process_io_pagefaults_total,
        process_swaps_total,
        process_disk_reads_total,
        process_disk_writes_total,
        process_signals_delivered_total,
        process_voluntary_context_switches_total,
        process_involuntary_context_switches_total
    ]),
    Expected = lists:sort([K || {K, V} <- Info, is_number(V)]).
