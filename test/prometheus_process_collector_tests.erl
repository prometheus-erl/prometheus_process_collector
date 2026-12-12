-module(prometheus_process_collector_tests).

-include_lib("eunit/include/eunit.hrl").

prometheus_format_test_() ->
    {foreach, fun prometheus_eunit_common:start/0, fun prometheus_eunit_common:stop/1, [
        fun test_process_collector/1
    ]}.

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
        ?_assertMatch({match, _}, re:run(Metrics, "process_uptime_seconds [1-9]")),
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
