%% CHG-2026-1216-01 Q1 fold (spec t_fa98aff8 §4 R6/R7; kanban t_851fee46):
%% owner-receipt telemetry — measurement-only span ring + event-loop lag
%% probe. Upstream anchor: gateway/session_worker_receipt_telemetry.py
%% (pinned guard C9a-d). Contract: never changes an outcome, never refuses
%% a call, never raises into the request path (I4: record/probe failures
%% degrade to DEBUG log only); no persistence writes in v1 (upstream
%% no-persistence contract — the estate `telemetry` table mirror is a
%% separate change class requiring its own ratification, spec R7).
%%
%% OTP-29 build drift measured 2027-01-01 (q_probe_ring2): ets:new
%% {max_size, N} is rejected (badarg, all table kinds) — the bounded ring
%% is an ordered_set keyed {ts_ms, unique_integer([monotonic])} with a
%% manual trim-to-bound after every insert (oldest key evicted first).
-module(ehr_receipt_telemetry).

-export([start_probe/0, stop_probe/0,
         record_span/4, recent_spans/0, loop_lag_samples/0,
         telemetry_enabled/0]).

-define(KILL_ENV, "HERMES_OWNER_RECEIPT_TELEMETRY").
-define(PROBE_NAME, ehr_receipt_probe).
-define(SPAN_TAB, ehr_receipt_spans).
-define(LAG_TAB, ehr_receipt_lag).
%% Defaults mirror upstream x1000 (spec §4 constants table):
%% _RING 256, _SLOW_SPAN_S 1.0, _LAG_ALERT_S 0.5, _LAG_PROBE_INTERVAL_S 1.0.
-define(DEFAULT_RING_SIZE, 256).
-define(DEFAULT_SLOW_SPAN_MS, 1000).
-define(DEFAULT_LAG_ALERT_MS, 500).
-define(DEFAULT_PROBE_INTERVAL_MS, 1000).
-define(SPAN_METHOD, <<"worker.prompt">>).
-define(SPAN_SUBOP, <<"prompt">>).

%% Kill-switch: default enabled; ONLY exact "0" disables (upstream != "0"
%% semantics, byte-identical env name; read at EVERY decision point —
%% record, probe tick, probe start; no redeploy needed).
-spec telemetry_enabled() -> boolean().
telemetry_enabled() ->
    case os:getenv(?KILL_ENV) of
        false -> true;
        "0" -> false;
        _ -> true
    end.

%% R6 step 1: idempotent probe start, called from do_ingest before the
%% first attempt. Never raises into the request path (I4).
-spec start_probe() -> ok.
start_probe() ->
    try
        case telemetry_enabled() of
            false -> ok;
            true ->
                case whereis(?PROBE_NAME) of
                    P when is_pid(P) ->
                        case erlang:is_process_alive(P) of
                            true -> ok;
                            false -> spawn_probe(probe_interval_ms())
                        end;
                    _ -> spawn_probe(probe_interval_ms())
                end
        end
    catch
        E:C -> log_debug("ehr_receipt_telemetry probe start failed: ~p:~p", [E, C])
    end.

%% Rollback surface (spec R10: kill-switch first, commit revert second);
%% not asserted by the guard battery (v1 has no cancellable-probe test).
-spec stop_probe() -> ok.
stop_probe() ->
    try
        case whereis(?PROBE_NAME) of
            P when is_pid(P) ->
                case erlang:is_process_alive(P) of
                    true -> erlang:exit(P, shutdown);
                    false -> ok
                end;
            _ -> ok
        end
    catch
        _:_ -> ok
    end.

%% R6 step 4 / R7 field parity: one span per attempt. elapsed_s stays
%% float-seconds rounded to 6 decimals (upstream field parity); ts_ms is
%% integer milliseconds (eHermes divergence from upstream float-seconds
%% `ts`, stated in spec R7). Kill-switch checked at every call.
-spec record_span(binary(), atom(), float(), term()) -> ok.
record_span(SessionId, Outcome, ElapsedS, ErrorTerm) ->
    try
        case telemetry_enabled() of
            false -> ok;
            true -> do_record_span(SessionId, Outcome, ElapsedS, ErrorTerm)
        end
    catch
        E:C -> log_debug("ehr_receipt_telemetry record failed: ~p:~p", [E, C])
    end.

do_record_span(SessionId, Outcome, ElapsedS, ErrorTerm) ->
    Tab = ensure_tab(?SPAN_TAB),
    TsMs = os:system_time(milli_seconds),
    Key = {TsMs, erlang:unique_integer([monotonic])},
    Span = #{ts_ms => TsMs,
             method => ?SPAN_METHOD,
             sub_operation => ?SPAN_SUBOP,
             session_id => SessionId,
             execution_id => execution_id(),
             elapsed_s => round6(ElapsedS),
             outcome => outcome_bin(Outcome),
             error => error_bin(ErrorTerm)},
    true = ets:insert(Tab, {Key, Span}),
    trim(Tab, ring_size()),
    %% S2 token family: DEBUG per span; INFO only slow or failed.
    %% OTP-29 build drift measured 2027-01-01 (q_probe_logging2):
    %% error_logger:debug_msg/2 is UNDEF on this build — logger:debug/2
    %% is the measured-working DEBUG-level emit.
    logger:debug("ehr_receipt_telemetry span: ~p", [Span]),
    case Outcome =:= error orelse ElapsedS * 1000.0 >= slow_span_ms() of
        true -> error_logger:info_msg("ehr_receipt_telemetry slow/failed span: ~p",
                                      [Span]);
        false -> ok
    end.

%% Probe surface (read-only, oldest-first lists; spec R7 fixates these two).
-spec recent_spans() -> [map()].
recent_spans() ->
    ring_rows(?SPAN_TAB).

-spec loop_lag_samples() -> [map()].
loop_lag_samples() ->
    ring_rows(?LAG_TAB).

ring_rows(Tab) ->
    case ets:info(Tab) of
        undefined -> [];
        _ -> [element(2, X) || X <- ets:tab2list(Tab)]
    end.

%% ---- probe process (1 Hz default; dedicated process, not gateway tick:
%% the gateway serializes admissions and must not be delayed by sampling) --

spawn_probe(Interval) ->
    _ = spawn(fun() ->
        try register(?PROBE_NAME, self()) of
            true -> probe_loop(Interval, erlang:monotonic_time(milli_seconds));
            _ -> ok
        catch
            _:_ -> ok
        end
    end).

probe_loop(Interval, TLast) ->
    receive after Interval -> ok end,
    TNow = erlang:monotonic_time(milli_seconds),
    LagMs = TNow - TLast - Interval,
    try
        case telemetry_enabled() of
            true -> record_lag_sample(LagMs);
            false -> ok
        end
    catch
        E:C -> log_debug("ehr_receipt_telemetry record failed: probe ~p:~p", [E, C])
    end,
    probe_loop(Interval, TNow).

%% S6 field names: #{ts_ms => Integer, lag_ms => Float}. INFO only past the
%% lag-alert threshold (upstream _LAG_ALERT_S 0.5 -> 500 ms).
record_lag_sample(LagMs) ->
    Tab = ensure_tab(?LAG_TAB),
    TsMs = os:system_time(milli_seconds),
    Key = {TsMs, erlang:unique_integer([monotonic])},
    Sample = #{ts_ms => TsMs, lag_ms => LagMs * 1.0},
    true = ets:insert(Tab, {Key, Sample}),
    trim(Tab, ring_size()),
    case LagMs >= lag_alert_ms() of
        true -> error_logger:info_msg("ehr_receipt_telemetry event-loop lag: ~p",
                                      [Sample]);
        false -> ok
    end.

%% ---- ring bound (measured drift: ets max_size unusable on this build) ---

ensure_tab(Name) ->
    case ets:info(Name) of
        undefined -> ets:new(Name, [named_table, public, ordered_set]);
        _ -> Name
    end.

%% One insert adds at most one row, so a single oldest-key delete restores
%% the bound. Ordered_set tab2list/first order = key order = oldest-first.
trim(Tab, Bound) ->
    case ets:info(Tab, size) of
        N when is_integer(N), N > Bound ->
            case ets:first(Tab) of
                '$end_of_table' -> ok;
                K -> true = ets:delete(Tab, K)
            end;
        _ -> ok
    end.

%% OTP-29 build drift measured 2027-01-01 (q_probe_round): erlang:round/2 is
%% UNDEF on this build (round/1 works). 6-decimal float rounding via trunc —
%% field parity with upstream preserved (float-seconds).
round6(F) when is_float(F) ->
    trunc(F * 1000000.0) / 1000000.0;
round6(F) when is_number(F) ->
    F * 1.0.

execution_id() ->
    try ehermes_store:new_id() of
        B when is_binary(B) -> B
    catch
        _:_ -> integer_to_binary(erlang:unique_integer([monotonic]))
    end.

outcome_bin(ok) -> <<"ok">>;
outcome_bin(_) -> <<"error">>.

error_bin(null) -> null;
error_bin(A) when is_atom(A) -> atom_to_binary(A, utf8);
error_bin(T) -> iolist_to_binary(io_lib:format("~tp", [T])).

%% OTP-29 build drift (q_probe_logging2 2027-01-01): error_logger:debug_msg/2
%% is UNDEF; logger:debug/2 measured-working. I4 contract: degrade to a
%% single DEBUG log line, never raise into the request path.
log_debug(Fmt, Args) ->
    logger:debug(Fmt, Args).

env_int(Key, Default) ->
    case application:get_env(ehermes, Key) of
        {ok, N} when is_integer(N), N >= 0 -> N;
        _ -> Default
    end.

ring_size() -> env_int(ehr_receipt_ring_size, ?DEFAULT_RING_SIZE).
slow_span_ms() -> env_int(ehr_receipt_slow_span_ms, ?DEFAULT_SLOW_SPAN_MS).
lag_alert_ms() -> env_int(ehr_receipt_lag_alert_ms, ?DEFAULT_LAG_ALERT_MS).
probe_interval_ms() -> env_int(ehr_receipt_probe_interval_ms, ?DEFAULT_PROBE_INTERVAL_MS).