#!/usr/bin/env escript
%% Receipt-timeout guard battery — CHG-2026-1216-01 fold (spec t_fa98aff8 §4 R9).
%% Adapted case-for-case from the certified upstream guard
%% test_receipt_retry_guard.py (pinned D4 sha256 9adac7f3cc5196ba8f0e51ae377d11eb18ec5878ac6ff78cda8e9512ec6c254a,
%% cross-checked against landed D5 sha256 ed28a61927d79bcd5d2b604de0ceb3a0414af1867ba9a4cfadb7f4786b554599)
%% to the eHermes OTP layout (ADR-0004 rule 1: zero Python in tree).
%% Harness precedent: test/infra_exempt_guard.escript (disposable node, halt exit code).
%%
%% RED-FROM-BIRTH BY DESIGN (org:D-146): this suite fails on the current tree
%% because the receipt-timeout semantics are NOT implemented yet. Every case
%% cites its upstream certified counterpart (C1-C9) and its expected red reason.
%% A case that is green today is a no-regression baseline (G7) or a regression
%% pin (G3a, G6-ii); it is never counted as a red case.
%%
%% Wired into scripts/run_tests.sh as DIR3 by the implementation card
%% t_851fee46 (commit 0530afc); invocation: escript test/receipt_timeout_guard.escript <repo> <dir>
%%
%% QUALITY-LANE EDIT (kanban t_7791fd76, 2027-01-01, suite sha re-pinned
%% post-edit — edit row in the fix commit message): three suite-harness
%% defects fixed on the wired leg at tested commit 0530afc, all independently
%% re-measured by this seat from RM probe evidence (t_67809d9b) + own probes:
%%  D1 capture dispatch: OTP-29 log/2 delivers (EventMap, ConfigMap) — the
%%     level atom lives INSIDE the event map; the pre-fix runtime-loaded
%%     capture module extracted level/msg from the config map -> {unknown}
%%     rows, prefix match never hit; runtime-loaded delivery also measured
%%     flaky. Fix: handler moved into this startup-loaded module with
%%     defensive msg-key discrimination, registered BEFORE application:start,
%%     primary logger level all (S2 debug delivery measured absent under the
%%     default primary config — rm_logger_probe default vs all runs).
%%  D2 G6/G10b arithmetic: blackhole provider timeout 1200 > seam min(S,B)
%%     = 1000 -> seam preempts -> R1 classify -> retry exhaustion != expected
%%     header_read_failed shape. Fix: provider timeout 800 < slice 1000.
%%  D3 latent sig_count: Sid parameter declared but ignored -> G6 absolute
%%     zero-check contaminated by g1's legitimate S1 row. Fix: structural
%%     session-id extraction + exact per-session filtering (narrowness
%%     strengthened).
%% No semantics weakened: S1-S5 byte-exact prefixes, G10 narrowness, G9 span
%% field checks preserved. No src/ touched (implementation semantics landed
%% at 0530afc; byte-exact emissions proven by independent raw capture).
%%
%% Runtime facts measured by probe on this OTP build (2027-01-01, q_probe2-4):
%%  - prompt-seam call timeout exit reason: {timeout,{gen_server,call,[Pid,{prompt,...},T]}}
%%  - callee crash propagates as catchable exit at ehr_gateway:do_ingest catch E:C
%%  - gen_server:call wire shape to a plain process: {'$gen_call',{Pid,Ref},Msg};
%%    reply via gen_server:reply(From, Reply) (no Tag wrap)
-module(receipt_timeout_guard).

-include("../src/ehermes.hrl").

-export([main/1, init/1, handle_event/2, handle_info/2, terminate/2,
         code_change/3, log/2]).

%% R8 signature prefixes (byte-exact eHermes set; upstream originals pinned in
%% spec §2.6 for census reference — upstream signatures stay byte-identical upstream).
-define(SIG_S1, <<"ehr_receipt_timeout: unanswered prompt receipt; will retry session=">>).
-define(SIG_S3, <<"ehr_receipt_timeout: authority exhausted; terminal session=">>).
-define(SIG_S4, <<"ehr_receipt_timeout: proven loss (epoch fence or dead session); terminal session=">>).
-define(SIG_S5, <<"ehr_receipt_timeout: unclassifiable failure at receipt seam; terminal session=">>).
-define(SIG_S2, <<"ehr_receipt_telemetry span: ">>).

%% R2/R7 fixed constants for the guard run (spec §4 table; defaults x1000).
%% Slice shortened from the 60000 ms default purely for guard runtime; the
%% arithmetic shape under test is identical (R2 gate reads the env keys).
-define(SLICE_MS, 1000).
-define(MARGIN_MS, 2000).
-define(RING_SIZE, 256).

%% Proven-loss cases need the R2 gate to HOLD after attempt 1 so the R5-I1
%% fence check fires before exhaustion: E+S+M = 1000+1000+2000 = 4000 < B.
-define(PROVEN_LOSS_BUDGET_MS, 8000).

main([Repo, Dir]) ->
    code:add_pathsa([filename:join(Repo, "ebin")]),
    ok = filelib:ensure_dir(filename:join(Dir, "x")),
    OkUrl = stub_ok_server(),
    BhUrl = stub_blackhole_server(),
    application:set_env(ehermes, mnesia_dir, Dir),
    application:set_env(ehermes, replica_floor, 1),
    application:set_env(ehermes, mirror_dir, filename:join(Dir, "mirror")),
    application:set_env(ehermes, mirror_interval_ms, 3600000),
    application:set_env(ehermes, divergence_poll_ms, 3600000),
    application:set_env(ehermes, cron_tick_ms, 3600000),
    application:set_env(ehermes, rate_limit_cooldown_ms, 300000),
    application:set_env(ehermes, model_configs, #{
        <<"guard-ok">> => #{url => OkUrl, timeout_ms => 2000},
        %% D2 fix (t_7791fd76): provider timeout MUST be < slice 1000 so the
        %% value-error path wins the seam race (see G6 arithmetic note).
        <<"guard-blackhole">> => #{url => BhUrl, timeout_ms => 800}}),
    application:set_env(ehermes, ehr_receipt_slice_ms, ?SLICE_MS),
    application:set_env(ehermes, ehr_receipt_margin_ms, ?MARGIN_MS),
    application:set_env(ehermes, ehr_receipt_ring_size, ?RING_SIZE),
    application:set_env(ehermes, ehr_receipt_slow_span_ms, 1000),
    application:set_env(ehermes, ehr_receipt_lag_alert_ms, 500),
    application:set_env(ehermes, ehr_receipt_probe_interval_ms, 1000),
    ok = application:start(ehermes),
    install_log_capture(),
    Fails = run_cases(),
    io:format("receipt-timeout guard: ~p failure(s)~n", [Fails]),
    halt(case Fails of 0 -> 0; _ -> 1 end).

run_cases() ->
    Checks = [{g1_retry_within_budget, fun g1/0},
              {g2_exhaustion_stop, fun g2/0},
              {g3_proven_loss_terminal, fun g3/0},
              {g4_lock_contention_divergence, fun g4/0},
              {g5_unclassifiable_terminal, fun g5/0},
              {g6_generic_timeout_fails_closed, fun g6/0},
              {g7_success_noop_baseline, fun g7/0},
              {g8_predicate_table, fun g8/0},
              {g9_telemetry_ring_probe_killswitch, fun g9/0},
              {g10_signature_narrowness, fun g10/0}],
    lists:foldl(fun({Name, Fun}, Acc) ->
        case safe(Fun) of
            ok -> io:format("PASS ~s~n", [Name]), Acc;
            {fail, D} -> io:format("FAIL ~s: ~s~n", [Name, D]), Acc + 1;
            {crash, E, R} ->
                io:format("FAIL ~s: crash ~p:~p~n", [Name, E, R]), Acc + 1;
            na -> io:format("N-A  ~s~n", [Name]), Acc
        end
    end, 0, Checks).

safe(Fun) ->
    try Fun() of
        ok -> ok;
        na -> na;
        Other -> {fail, fmt(Other)}
    catch
        throw:{fail, D} -> {fail, D};
        E:R ->
            St = process_info(self(), current_stacktrace),
            io:format("  crash stack: ~p~n", [St]),
            {crash, E, R}
    end.

%% ---- G1 (== upstream C1): unanswered prompt receipt, headroom available ----
%% Upstream base: hard-interrupt (the bug). Upstream proposed: retry within
%% headroom, no interrupt. eHermes today: timeout falls into the generic
%% session_call_failed catch — NO classification, NO retry loop.
%% Red reason expected today: generic shape where {ok,...}-after-retry expected.
%% Arithmetic (R2): slice=1000, margin=2000, B=meta.timeout_ms=4500.
%%   post-impl: attempt 1 min(1000,4500)=1000 -> fails E=1000 -> gate
%%   1000+1000+2000=4000 < 4500 -> retry; stub replies immediately on attempt 2
%%   -> {ok,...}, S1 once, no S3.
%%   today: call timeout = meta.timeout_ms = 4500 < stub delay 5000 -> timeout
%%   exit -> session_call_failed.
g1() ->
    Sid = <<"guard-g1">>,
    Tab = counter_tab(g1),
    Pid = prompt_stub(5000, Tab),
    seed_session(Sid, Pid),
    case ingest(Sid, <<"guard-ok">>, 4500) of
        {ok, _} ->
            expect(sig_count(?SIG_S1, Sid) >= 1,
                   "G1 post-impl contract: S1 retry signature absent after ok-after-retry"),
            expect(sig_count(?SIG_S3, Sid) =:= 0, "G1 exhausted signature present (must not fire)"),
            ok;
        {error, {session_call_failed, _, {timeout, _}}} ->
            throw({fail, "G1 red: timeout fell into generic session_call_failed shape "
                         "(no receipt classification / retry loop today)"});
        {error, R} ->
            throw({fail, "G1 unexpected error shape " ++ fmt(R)});
        Other ->
            throw({fail, "G1 unexpected outcome " ++ fmt(Other)})
    end.

%% ---- G2 (== upstream C2): receipt timeout with authority exhausted ----
%% Upstream BOTH variants: stop + interrupt (authority-exhaustion guard).
%% eHermes today: generic error only — no receipt shapes at all.
%% Red reason expected today: exhausted shape absent.
%% Arithmetic (R2 spec anchor B=30000 ported in ms with fast slice):
%%   attempt 1 min(1000,3000)=1000 -> fails E=1000 -> gate 1000+1000+2000=4000
%%   >= 3000 -> terminal exhaustion, SINGLE attempt chain.
g2() ->
    Sid = <<"guard-g2">>,
    Tab = counter_tab(g2),
    Pid = never_reply_stub(Tab),
    seed_session(Sid, Pid),
    case ingest(Sid, <<"guard-ok">>, 3000) of
        {error, {receipt_authority_exhausted, Sid}} ->
            expect(sig_count(?SIG_S3, Sid) >= 1, "G2 exhausted signature absent"),
            expect(counter_get(Tab) =:= 1,
                   "G2 retry chain not bounded by gate (attempts /= 1)"),
            ok;
        {error, {session_call_failed, _, _}} ->
            throw({fail, "G2 red: no receipt-authority-exhausted shape -- "
                         "timeout fell into generic session_call_failed (semantics absent)"});
        {error, R} ->
            throw({fail, "G2 unexpected error shape " ++ fmt(R)});
        Other ->
            throw({fail, "G2 unexpected outcome " ++ fmt(Other)})
    end.

%% ---- G3 (== upstream C3, GUARD PRESERVED): proven lease loss never retried ----
%% Upstream: rowcount-0 renewal proves successor reclaim -> hard interrupt with
%% lease-lost reason. eHermes proof mechanism diverges: epoch fence + liveness.
%% G3a regression pin (green today, must stay green): stale-epoch write fenced.
%% G3b red today: stale session takes no proven-loss classification — today the
%% prompt times out generically (the seeded stub never replies); expected
%% post-impl shape is fixed by R3/R5-I1.
%% Trigger used: LIVE never-replying stub + session row fenced to a newer
%% epoch -> post-impl I1 fence check (R5) must classify proven loss before the
%% first retry (budget sized so the R2 gate HOLDS: 4000 < 8000).
g3() ->
    Sid = <<"guard-g3">>,
    %% G3a: stale-epoch write is fenced (regression pin, green today)
    Now = os:system_time(milli_seconds),
    Row = #session{id = Sid, profile = <<"guard">>, persona = undefined,
                    channel = undefined, status = active, lease_node = node(),
                    epoch = 1, version = 1, created_ms = Now, updated_ms = Now,
                    meta = #{}},
    {ok, E1} = ehermes_store:write(sessions, Sid, Row),
    {ok, E2} = ehermes_store:fence(<<"guard-g3">>),
    expect(E2 > E1, "G3a fence did not bump epoch"),
    case ehermes_store:write(sessions, Sid, Row#session{epoch = E1}, E1) of
        {error, epoch_fence} -> ok;
        UnxG3a -> throw({fail, "G3a stale-epoch write not fenced: " ++ fmt(UnxG3a)})
    end,
    %% G3b: proven-loss classification at the receipt seam
    Tab = counter_tab(g3),
    Pid = never_reply_stub(Tab),
    seed_session(Sid, Pid),
    case ingest(Sid, <<"guard-ok">>, ?PROVEN_LOSS_BUDGET_MS) of
        {error, {proven_lease_loss, Sid}} ->
            expect(sig_count(?SIG_S4, Sid) >= 1, "G3 proven-loss signature absent"),
            expect(counter_get(Tab) =:= 1, "G3 proven loss was retried (guard violated)"),
            ok;
        {error, {session_call_failed, _, _}} ->
            throw({fail, "G3 red: no proven_lease_loss shape -- fence/liveness "
                         "classification absent today (generic timeout shape)"});
        {ok, _} ->
            throw({fail, "G3 red: session silently restarted/succeeded despite "
                         "fenced stale epoch -- no proven-loss classification today"});
        UnxG3b ->
            throw({fail, "G3 unexpected outcome " ++ fmt(UnxG3b)})
    end.

%% ---- G4 (== upstream C4): SQLite lock contention retry branch ----
%% N/A divergence recorded per spec R9 G4: eHermes has no SQLite lock seam at
%% the Mnesia door — do NOT invent semantics. The predicate-level non-conflation
%% (lock text is never receipt-classified) is asserted in G8 (== upstream C8d).
g4() -> na.

%% ---- G5 (== upstream C5): unclassifiable error, fail-closed ----
%% Upstream BOTH variants: hard interrupt. eHermes today: generic
%% session_call_failed shape preserved (green part); S5 signature absent (red
%% part). Post-impl: shape preserved byte-for-byte + S5 emitted.
g5() ->
    Sid = <<"guard-g5">>,
    Pid = crash_stub(),
    seed_session(Sid, Pid),
    Before = sig_count(?SIG_S5, Sid),
    case ingest(Sid, <<"guard-ok">>, 5000) of
        {error, {session_call_failed, _, _}} ->
            After = sig_count(?SIG_S5, Sid),
            expect(After > Before,
                   "G5 red: unclassifiable failure took no S5 signature (semantics absent)"),
            ok;
        {ok, _} ->
            throw({fail, "G5 crash stub did not fail closed"});
        Other ->
            throw({fail, "G5 unexpected outcome " ++ fmt(Other)})
    end.

%% ---- G6 (== upstream C6): generic timeout must NOT become retryable ----
%% Upstream: narrow classification — only the exact marker is reclassified.
%% eHermes seam binding (R1): model/provider timeout shapes never qualify.
%% (i) predicate red today: is_receipt_timeout/1 undefined (== upstream base
%%     C8-base AttributeError approach). (ii) no-retry green today and post-impl.
%% (iii) S1 narrowness red today (absent) / must stay 0 post-impl.
%% ARITHMETIC re-derived (t_7791fd76 D2): R4 seam timeout = min(S,B) =
%% min(1000,8000) = 1000. At provider timeout 1200 the seam always fires
%% first -> R1 prompt-seam classification -> retry chain to exhaustion ->
%% observed {receipt_authority_exhausted,guard-g6} != expected
%% {header_read_failed,timeout}, count 5 != 1 (G1+G6 jointly unsatisfiable:
%% G1's gate arithmetic mandates seam < 1500, G6 needs provider < seam).
%% Provider timeout set to 800 < slice 1000 -> provider value-error fires
%% first -> passes through unchanged, count 1, no retry, no S1.
%% SPEC-DIVERGENCE note (spec record, per t_7791fd76 body): upstream C6's
%% provider-value-error vs receipt-seam-timeout distinction collapses in
%% eHermes whenever provider timeout >= seam timeout — the prompt seam wraps
%% the whole turn.
g6() ->
    Sid = <<"guard-g6">>,
    BhTab = counter_tab(bh_http2),
    Before = counter_get(BhTab),
    case ingest(Sid, <<"guard-blackhole">>, 8000) of
        {error, {header_read_failed, timeout}} ->
            expect(counter_get(BhTab) - Before =:= 1,
                   "G6 receipt retry fired on a provider timeout (narrowness violated)");
        {error, R} ->
            throw({fail, "G6 unexpected error shape " ++ fmt(R)});
        Other ->
            throw({fail, "G6 unexpected outcome " ++ fmt(Other)})
    end,
    %% predicate absence == upstream base C8-base red approach
    case ehr_receipt_timeout:is_receipt_timeout(<<"header_read_failed">>) of
        false -> ok;
        true -> throw({fail, "G6 provider timeout text classified as receipt timeout"})
    end,
    expect(sig_count(?SIG_S1, Sid) =:= 0,
           "G6 S1 emitted for a non-R1 failure (narrowness violated)").

%% ---- G7 (== upstream C7): successful turn — no-op baseline ----
%% GREEN TODAY BY DESIGN (no-regression baseline per spec R9): assert the
%% success path stays untouched post-impl — no retry (exactly one model
%% request), status stamp + persistence hooks unchanged.
g7() ->
    Sid = <<"guard-g7">>,
    Tab = counter_tab(ok_http),
    Before = counter_get(Tab),
    case ingest(Sid, <<"guard-ok">>, 10000) of
        {ok, Result} ->
            expect(maps:get(content, Result, <<>>) =:= <<"stub-ok">>,
                   "G7 content missing"),
            expect(counter_get(Tab) - Before =:= 1,
                   "G7 success path retried (must be single-attempt)"),
            Msgs = [M || {_, M} <- ehermes_store:scan(messages),
                      element(1, M) =:= message, M#message.session_id =:= Sid],
            expect(length(Msgs) >= 1, "G7 turn not persisted"),
            case ehermes_store:read(gateway_status, <<"guard">>) of
                {ok, _} -> ok;
                Other -> throw({fail, "G7 gateway status not stamped: " ++ fmt(Other)})
            end,
            ok;
        Other ->
            throw({fail, "G7 success path broken: " ++ fmt(Other)})
    end.

%% ---- G8 (== upstream C8a-i): classification predicate table ----
%% Red today: module absent (undefined function == upstream base C8-base).
%% Post-impl: exact-marker table per spec R1 / §2.2, case-insensitive
%% substring over the lowercased text; narrow against everything else.
g8() ->
    T = fun ehr_receipt_timeout:is_receipt_timeout/1,
    expect(T(<<"worker_receipt_timeout">>) =:= true, "G8 marker text must classify"),
    expect(T(<<"TimeoutError('worker_receipt_timeout')">>) =:= true,
           "G8 RPC-wrapped string form must classify (== C8b)"),
    expect(T(<<"Worker_Receipt_Timeout">>) =:= true,
           "G8 case-insensitive substring (== C8a str().lower() rule)"),
    expect(T(<<"read timeout after 20s">>) =:= false,
           "G8 generic timeout must NOT classify (== C8c/C6)"),
    expect(T(<<"database is locked">>) =:= false,
           "G8 lock text must NOT classify as receipt timeout (== C8d)"),
    expect(T(<<"{replicas_below_N,1,1}">>) =:= false,
           "G8 floor refusal must NOT classify (protocol S7)"),
    expect(T(<<"unknown_call">>) =:= false,
           "G8 unknown_call must NOT classify"),
    ok.

%% ---- G9 (== upstream C9a-d): telemetry ring, probe, kill-switch ----
%% Red today: ehr_receipt_telemetry module absent. Post-impl per R7:
%% ring bounded 256 (ets), spans recorded per attempt with field parity,
%% kill-switch env HERMES_OWNER_RECEIPT_TELEMETRY exact "0" disables, read at
%% every decision point, lag probe at 1 Hz with {ts_ms, lag_ms} samples.
%% Divergence recorded: v1 contract has no cancellable-probe API surface, so
%% the strict C9c "cancellable" half is not assertable here — presence, rate
%% and shape are asserted instead (spec R7 fixates recent_spans/0 +
%% loop_lag_samples/0 only).
g9() ->
    %% positive span presence + field shape (parity with upstream §2.6 fields)
    _ = ingest(<<"guard-g9a">>, <<"guard-ok">>, 10000),
    Spans = ehr_receipt_telemetry:recent_spans(),
    expect(is_list(Spans) andalso length(Spans) >= 1, "G9 no spans recorded"),
    case [S || S <- Spans, span_session(S) =:= <<"guard-g9a">>] of
        [Span | _] -> check_span_fields(Span);
        [] -> throw({fail, "G9 span for guard-g9a absent from ring"})
    end,
    %% S2 DEBUG signature present (parity token family)
    expect(sig_count(?SIG_S2, <<"guard-g9a">>) >= 1,
           "G9 S2 span DEBUG signature absent"),
    %% kill-switch: exact "0" records nothing (== C9d)
    N0 = length(ehr_receipt_telemetry:recent_spans()),
    os:putenv("HERMES_OWNER_RECEIPT_TELEMETRY", "0"),
    try
        _ = ingest(<<"guard-g9k">>, <<"guard-ok">>, 10000),
        N1 = length(ehr_receipt_telemetry:recent_spans()),
        expect(N1 =:= N0, "G9 kill-switch did not stop recording"),
        expect(not lists:any(fun(S) -> span_session(S) =:= <<"guard-g9k">> end,
                              ehr_receipt_telemetry:recent_spans()),
               "G9 suppressed session present in ring")
    after
        os:unsetenv("HERMES_OWNER_RECEIPT_TELEMETRY")
    end,
    %% switch back on: recording resumes with no redeploy
    _ = ingest(<<"guard-g9r">>, <<"guard-ok">>, 10000),
    expect(lists:any(fun(S) -> span_session(S) =:= <<"guard-g9r">> end,
                      ehr_receipt_telemetry:recent_spans()),
           "G9 recording did not resume after switch off->on"),
    %% ring bound: 260 ingests -> ring length exactly 256 (== C9b _RING)
    [begin _ = ingest(<<"guard-g9-ring">>, <<"guard-ok">>, 10000) end
     || _ <- lists:seq(1, 260)],
    expect(length(ehr_receipt_telemetry:recent_spans()) =:= ?RING_SIZE,
           "G9 ring bound violated"),
    %% lag probe: 1 Hz sample surface + shape (== C9c presence half)
    timer:sleep(1400),
    case ehr_receipt_telemetry:loop_lag_samples() of
        L when is_list(L), length(L) >= 1 ->
            S6 = lists:last(L),
            expect(maps:is_key(ts_ms, S6) andalso is_integer(maps:get(ts_ms, S6)),
                   "G9 lag sample ts_ms missing/not integer"),
            expect(maps:is_key(lag_ms, S6) andalso is_number(maps:get(lag_ms, S6)),
                   "G9 lag sample lag_ms missing/not number (S6 field names)"),
            ok;
        Other -> throw({fail, "G9 lag probe samples absent: " ++ fmt(Other)})
    end.

%% ---- G10 (gap closure flagged by t_90c2cc82): signature narrowness ----
%% Upstream guards never asserted the receipt warning signature string
%% (flag-only gap, spec §2.6 / t_cfb0ffd6 comment #367 routing). This case
%% closes it: S1 iff R1-classified; S2-S6 per case (spec R8).
%% Red today: signatures absent. Post-impl: each fires for its case and S1
%% NEVER fires for a non-R1 failure.
g10() ->
    %% (a) retry case -> S1 fires, no S3
    SidA = <<"guard-g10r">>,
    TabA = counter_tab(g10a),
    seed_session(SidA, prompt_stub(5000, TabA)),
    B0 = sig_count(?SIG_S1, SidA),
    B1 = sig_count(?SIG_S3, SidA),
    _ = ingest(SidA, <<"guard-ok">>, 4500),
    expect(sig_count(?SIG_S1, SidA) - B0 >= 1, "G10a S1 absent on retry case"),
    expect(sig_count(?SIG_S3, SidA) =:= B1, "G10a S3 fired on retry case"),
    %% (b) generic provider timeout -> S1 NEVER (narrowness, == C6). Shares
    %% the guard-blackhole model; inherits the D2 arithmetic fix (800 < slice).
    SidB = <<"guard-g10g">>,
    B2 = sig_count(?SIG_S1, SidB),
    _ = ingest(SidB, <<"guard-blackhole">>, 8000),
    expect(sig_count(?SIG_S1, SidB) =:= B2,
           "G10b S1 fired for a non-R1 failure (narrowness violated)"),
    %% (c) exhaustion case -> S3
    SidC = <<"guard-g10e">>,
    TabC = counter_tab(g10c),
    seed_session(SidC, never_reply_stub(TabC)),
    B3 = sig_count(?SIG_S3, SidC),
    _ = ingest(SidC, <<"guard-ok">>, 3000),
    expect(sig_count(?SIG_S3, SidC) - B3 >= 1, "G10c S3 absent on exhaustion case"),
    %% (d) unclassifiable case -> S5
    SidD = <<"guard-g10u">>,
    seed_session(SidD, crash_stub()),
    B4 = sig_count(?SIG_S5, SidD),
    _ = ingest(SidD, <<"guard-ok">>, 5000),
    expect(sig_count(?SIG_S5, SidD) - B4 >= 1, "G10d S5 absent on unclassifiable case"),
    %% (e) proven-loss case -> S4 (budget sized so the gate holds, see G3)
    SidE = <<"guard-g10p">>,
    Now = os:system_time(milli_seconds),
    Row = #session{id = SidE, profile = <<"guard">>, persona = undefined,
                    channel = undefined, status = active, lease_node = node(),
                    epoch = 1, version = 1, created_ms = Now, updated_ms = Now,
                    meta = #{}},
    {ok, _} = ehermes_store:write(sessions, SidE, Row),
    {ok, _} = ehermes_store:fence(<<"guard-g10p">>),
    TabE = counter_tab(g10e),
    seed_session(SidE, never_reply_stub(TabE)),
    B5 = sig_count(?SIG_S4, SidE),
    _ = ingest(SidE, <<"guard-ok">>, ?PROVEN_LOSS_BUDGET_MS),
    expect(sig_count(?SIG_S4, SidE) - B5 >= 1,
           "G10e S4 absent on proven-loss case"),
    ok.

%% ---- harness helpers ------------------------------------------------------------

install_log_capture() ->
    %% OTP-29 measured dispatch facts (2027-01-01; rm_logger_probe default+all
    %% runs and probe_guard_ctx raw capture — kanban t_67809d9b / t_851fee46
    %% evidence attachments):
    %%  - log/2 handlers receive (EventMap, ConfigMap): the level atom lives
    %%    INSIDE the event map (level => warning), the config map carries
    %%    id/module/formatter and never msg. The pre-fix capture module named
    %%    the args (Level, Event) and extracted level/msg from the config map
    %%    -> {unknown,<<"unknown">>} rows -> prefix match never hit.
    %%  - under the DEFAULT primary logger config, debug-level events are
    %%    never delivered to handlers at all (rm_logger_probe default run:
    %%    logger:debug absent; level=all run: present) -> S2 unsatisfiable
    %%    without raising the primary level.
    %%  - delivery to runtime-loaded (compile+load_file) handler modules is
    %%    flaky (probe_cap16: 1 event to the runtime module, 0 to the
    %%    startup-loaded main module; probe_guard_ctx: 1/2 to the runtime
    %%    capture module vs 2/2 to the startup-loaded main module). The
    %%    escript main module IS startup-loaded and measured reliable in both
    %%    probe runs -> the capture handler lives in this module (log/2 +
    %%    handler callbacks exported) and is registered BEFORE
    %%    application:start so app-start emissions are captured too.
    %%  - error_logger legacy events arrive as msg => {report, #{format => F,
    %%    args => A, label => ...}}; native logger:debug/2 arrives as a plain
    %%    {Format, Args} tuple. text_of/1 below handles both shapes.
    logger:set_primary_config(level, all),
    ok = logger:add_handler(receipt_guard_lh, ?MODULE, #{}),
    %% probe9 measured: bare ok on this build
    case logger:remove_handler(default) of
        ok -> ok;
        {error, {not_found, default}} -> ok;
        Other -> throw({fail, "default logger handler removal: " ++ fmt(Other)})
    end.

%% ---- logger capture handler (startup-loaded receiver; see install_log_capture) ----

log(A, B) ->
    %% Defensive arg discrimination: the event map is whichever argument
    %% carries a msg key (the config map carries id/module/formatter, never
    %% msg). Handles the measured OTP-29 (EventMap, ConfigMap) shape without
    %% trusting arg order, and a (Level, Event) shape if a build dispatches it.
    case is_map(A) andalso maps:is_key(msg, A) of
        true -> record_event(A);
        false ->
            case is_map(B) andalso maps:is_key(msg, B) of
                true -> record_event(B);
                false -> ok
            end
    end.

record_event(Event) ->
    Tab = ensure_capture_tab(),
    ets:insert(Tab, {maps:get(level, Event, unknown),
                      text_of(maps:get(msg, Event, unknown)),
                      extract_sid(Event)}),
    ok.

ensure_capture_tab() ->
    case ets:info(ehr_guard_capture) of
        undefined -> ets:new(ehr_guard_capture, [named_table, public, bag]);
        _ -> ehr_guard_capture
    end.

%% Session-id extraction for per-session narrowness (D3): S1/S3/S4/S5 arrive
%% as error_logger report events with args => [Sid]; telemetry S2 spans arrive
%% as logger:debug("...span: ~p", [SpanMap]) plain-tuple msg with session_id
%% inside the map; the notice span likewise via report args [SpanMap].
extract_sid(Event) ->
    case maps:get(msg, Event, none) of
        {report, #{args := [Sid]}} when is_binary(Sid) -> Sid;
        {report, #{args := [Span]}} when is_map(Span) -> maps:get(session_id, Span, none);
        {_Format, [Sid]} when is_binary(Sid) -> Sid;
        {_Format, [Span]} when is_map(Span) -> maps:get(session_id, Span, none);
        _ -> none
    end.

text_of({report, #{format := F, args := A}}) ->
    try list_to_binary(io_lib:format(F, A))
    catch _:_ -> list_to_binary(io_lib:format("~tp", [F]))
    end;
text_of({string, B}) when is_binary(B) -> B;
text_of(T) -> list_to_binary(io_lib:format("~tp", [T])).

init(_) -> {ok, 0}.
handle_event(_E, S) -> {ok, S}.
handle_info(_I, S) -> {ok, S}.
terminate(_R, _S) -> ok.
code_change(_V, S, _E) -> {ok, S}.

counter_tab(Key) ->
    Tab = list_to_atom("guard_counter_" ++ atom_to_list(Key)),
    case ets:info(Tab) of
        undefined -> ets:new(Tab, [named_table, public, set]);
        _ -> Tab
    end.

counter_get(Tab) ->
    case ets:lookup(Tab, count) of
        [{_, N}] -> N;
        [] -> 0
    end.

counter_bump(Tab) ->
    ets:update_counter(Tab, count, 1, {count, 0}).

%% Stub session process: first prompt call delayed past the attempt timeout
%% (today: generic timeout shape; post-impl: attempt 1 fails), every later
%% call answered immediately (post-impl attempt 2 succeeds -> G1 {ok}).
%% probe10 measured: `spawn(fun Loop(N) -> ... end, 0)` parses as spawn/2 and
%% raises badarg — the named fun must run through a zero-arity wrapper.
prompt_stub(Delay, Tab) ->
    Loop = fun Inner(N) ->
        receive
            {'$gen_call', From, {prompt, _Ms, _Opts}} ->
                counter_bump(Tab),
                case N of
                    0 ->
                        spawn(fun() ->
                            timer:sleep(Delay),
                            gen_server:reply(From, {ok, #{content => <<"stub-ok">>}})
                        end),
                        Inner(1);
                    _ ->
                        gen_server:reply(From, {ok, #{content => <<"stub-ok">>}}),
                        Inner(N + 1)
                end
        after 10000 -> ok end
    end,
    spawn(fun() -> Loop(0) end).

never_reply_stub(Tab) ->
    spawn(fun() ->
        receive
            {'$gen_call', _From, {prompt, _Ms, _Opts}} -> counter_bump(Tab)
        after 10000 -> ok end
    end).

crash_stub() ->
    spawn(fun() ->
        receive
            {'$gen_call', _From, {prompt, _Ms, _Opts}} -> exit(guard_boom)
        after 10000 -> ok end
    end).

seed_session(Sid, Pid) ->
    true = ets:insert(ehr_gateway_sessions, {Sid, Pid}).

ingest(Sid, Model, TimeoutMs) ->
    ehr_gateway:ingest(<<"guard">>, #{session_id => Sid,
                                      prompt => <<"guard prompt">>,
                                      model => Model,
                                      meta => #{timeout_ms => TimeoutMs}}).

sig_count(Sig, Sid) ->
    %% Per-session narrowness (D3 fix): prefix match on the formatted text AND
    %% exact session-id equality on the structurally extracted sid. The
    %% pre-fix version ignored its Sid parameter (declared, unused) — G6's
    %% absolute zero-check would otherwise count g1's legitimate S1 row
    %% (cross-case contamination); exact equality also avoids substring
    %% prefix collisions (guard-g1 is a prefix of guard-g10r).
    case ets:info(ehr_guard_capture) of
        undefined -> 0;
        _ ->
            lists:foldl(fun({_L, Bin, RSid}, Acc) ->
                case binary:match(Bin, Sig) of
                    nomatch -> Acc;
                    _ -> case RSid of
                             Sid -> Acc + 1;
                             _ -> Acc
                         end
                end
            end, 0, ets:tab2list(ehr_guard_capture))
    end.

span_session(Span) when is_map(Span) ->
    maps:get(session_id, Span, undefined).

check_span_fields(Span) ->
    expect(maps:is_key(ts_ms, Span) andalso is_integer(maps:get(ts_ms, Span)),
           "G9 span ts_ms missing/not integer"),
    expect(maps:is_key(elapsed_s, Span) andalso is_number(maps:get(elapsed_s, Span)),
           "G9 span elapsed_s missing/not number (float-seconds parity)"),
    expect(maps:is_key(outcome, Span),
           "G9 span outcome missing"),
    expect(maps:is_key(method, Span),
           "G9 span method missing").

%% Stub OpenAI-completions server (buffered JSON path: provider prefers SSE
%% only when content-type says text/event-stream; application/json takes the
%% buffered finish_buffered path). Counts accepted connections in
%% counter_tab(ok_http) — G7 reads that fixed name.
stub_ok_server() ->
    Tab = counter_tab(ok_http),
    {ok, L} = gen_tcp:listen(0, [list, {active, false}, {packet, raw}]),
    {ok, Port} = inet:port(L),
    spawn(fun() -> accept_loop(L, Tab) end),
    <<"http://127.0.0.1:", (integer_to_binary(Port))/binary>>.

%% Blackhole stub: accepts, never answers (provider timeout fires). Counts in
%% counter_tab(bh_http2) — G6 reads that fixed name.
stub_blackhole_server() ->
    Tab = counter_tab(bh_http2),
    {ok, L} = gen_tcp:listen(0, [list, {active, false}, {packet, raw}]),
    {ok, Port} = inet:port(L),
    spawn(fun() -> bh_accept_loop(L, Tab) end),
    <<"http://127.0.0.1:", (integer_to_binary(Port))/binary>>.

accept_loop(L, Tab) ->
    case gen_tcp:accept(L) of
        {ok, S} ->
            counter_bump(Tab),
            spawn(fun() -> serve_ok(S) end),
            accept_loop(L, Tab);
        {error, _} -> ok
    end.

serve_ok(S) ->
    _ = recv_drain(S, <<>>),
    Body = <<"{\"choices\":[{\"message\":{\"content\":\"stub-ok\"},\"finish_reason\":\"stop\"}]}">>,
    Resp = ["HTTP/1.1 200 OK\r\n",
            "Content-Type: application/json\r\n",
            "Content-Length: ", integer_to_binary(byte_size(Body)), "\r\n",
            "Connection: close\r\n\r\n", Body],
    _ = gen_tcp:send(S, Resp),
    timer:sleep(50),
    gen_tcp:close(S).

recv_drain(S, Acc) ->
    case gen_tcp:recv(S, 0, 200) of
        %% probe10 measured: this build returns CHARLISTS from gen_tcp:recv
        %% (raw packet mode) — list_to_binary before the binary append, else
        %% <<Acc/binary, Data/binary>> raises badarg and the handler dies.
        {ok, Data} when is_list(Data) ->
            recv_drain(S, <<Acc/binary, (list_to_binary(Data))/binary>>);
        {ok, Data} when is_binary(Data) ->
            recv_drain(S, <<Acc/binary, Data/binary>>);
        {error, _} -> Acc
    end.

bh_accept_loop(L, Tab) ->
    case gen_tcp:accept(L) of
        {ok, S} ->
            counter_bump(Tab),
            spawn(fun() ->
                _ = recv_drain(S, <<>>),
                timer:sleep(6000),
                gen_tcp:close(S)
            end),
            bh_accept_loop(L, Tab);
        {error, _} -> ok
    end.

expect(true, _D) -> ok;
expect(false, D) -> throw({fail, D});
expect(Other, D) -> throw({fail, D ++ " (got " ++ fmt(Other) ++ ")"}).

fmt(T) -> io_lib:format("~tp", [T]).