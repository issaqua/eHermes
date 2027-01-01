#!/usr/bin/env escript
%% CHG-2026-1217-02 fold guard battery (ADR-0007 M12) — adapted from the
%% certified upstream guard test_infra_exempt_guard.py (sha256 0844613f...)
%% to the eHermes layout: disposable node, zero Python (ADR-0004 rule 1),
%% no writes outside the run dir. Fixture bytes are the certified ones.
-module(infra_exempt_guard).

-include("../src/ehermes.hrl").

-export([main/1]).

-define(SIG, <<"infra:Kanban owner refused: Kanban execution unknown; retained by owner">>).
-define(MARKER_TEXT,
        <<"Session: local-test Kanban owner refused: Kanban execution unknown; retained by owner">>).
-define(LOCK, <<"guardhost:424242">>).

main([Repo, Dir]) ->
    code:add_pathsa([filename:join(Repo, "ebin")]),
    ok = filelib:ensure_dir(filename:join(Dir, "x")),
    application:set_env(ehermes, mnesia_dir, Dir),
    application:set_env(ehermes, replica_floor, 1),
    application:set_env(ehermes, mirror_dir, filename:join(Dir, "mirror")),
    application:set_env(ehermes, mirror_interval_ms, 3600000),
    application:set_env(ehermes, divergence_poll_ms, 3600000),
    application:set_env(ehermes, cron_tick_ms, 3600000),
    application:set_env(ehermes, rate_limit_cooldown_ms, 300000),
    ok = application:start(ehermes),
    Fails = run_cases(),
    io:format("infra-exempt guard: ~p failure(s)~n", [Fails]),
    erlang:halt(case Fails of 0 -> 0; _ -> 1 end).

run_cases() ->
    Checks = [{v1_exempt_requeue, fun v1/0},
              {v2_cap_sticky_escalation, fun v2/0},
              %% Upstream label parity restored by the F-1 fix (kanban
              %% t_0072e146, ADR-0007 §7 change request): upstream V3a is the
              %% terminal-provider case and V3d the protocol-violation-below-
              %% budget case; the pre-fix in-tree guard had relabelled V3a as
              %% the violation guard and reinterpreted V3d as counted-as-today
              %% -- the divergence quality-engineer certified as F-1 (battery
              %% row V3d failed all four modes). V3f/V3g/V3h extend the
              %% violation-streak path: at-budget force trip, kill-switch
              %% identity, streak break by a generic crash.
              {v3a_terminal_provider_sticky, fun v3a/0},
              {v3b_generic_crash_counting, fun v3b/0},
              {v3c_owner_restart_not_exempt, fun v3c/0},
              {v3d_protocol_violation_below_budget, fun v3d/0},
              {v3e_quota_wall_never_counted, fun v3e/0},
              {v3f_protocol_violation_at_budget_force_trip, fun v3f/0},
              {v3g_kill_switch_identical_violation_budget, fun v3g/0},
              {v3h_streak_break_by_generic_crash, fun v3h/0},
              {v4_kill_switch, fun v4/0},
              {v5_cooldown_spacing, fun v5/0}],
    lists:foldl(fun({Name, Fun}, Acc) ->
        case safe(Fun) of
            ok -> io:format("PASS ~s~n", [Name]), Acc;
            {fail, D} -> io:format("FAIL ~s: ~s~n", [Name, D]), Acc + 1;
            {crash, E, R} ->
                io:format("FAIL ~s: crash ~p:~p~n", [Name, E, R]), Acc + 1
        end
    end, 0, Checks).

safe(Fun) ->
    try Fun() of
        ok -> ok;
        Other -> {fail, fmt(Other)}
    catch
        throw:{fail, D} -> {fail, D};
        E:R -> {crash, E, R}
    end.

%% ---- V1: exempt requeue, counter untouched, breaker never trips --------

v1() ->
    {B, C} = seed_card(<<"v1">>),
    seed_worker_lost(C),
    D = death(C, B, ?MARKER_TEXT),
    case ehr_kanban_accounting:record(D, #{}) of
        {exempt_requeue, ?SIG, 1} -> ok;
        Other -> throw({fail, "V1 outcome " ++ fmt(Other)})
    end,
    expect(card_status(C) =:= todo, "V1 card not todo"),
    expect(counted_of(C) =:= [], "V1 counted events present (counter must stay untouched)"),
    In = infra_of(C, ?SIG),
    expect(length(In) =:= 1, "V1 infra events != 1"),
    In1 = hd(In),
    expect(In1#kanban_event.infra_ordinal =:= 1, "V1 ordinal != 1"),
    expect(In1#kanban_event.infrastructure =:= true, "V1 infra stamp missing"),
    Runs = runs_of(C),
    expect(length(Runs) =:= 1, "V1 runs != 1"),
    Run1 = hd(Runs),
    expect(Run1#kanban_run.infrastructure =:= true, "V1 run infra stamp missing"),
    expect(Run1#kanban_run.infra_signature =:= ?SIG, "V1 run signature missing"),
    %% kill-switch parity: classify agrees
    expect(ehr_kanban_accounting:classify(D) =:= {ok, ?SIG}, "V1 classify mismatch"),
    ok.

%% ---- V2: cap 2 -> sticky block + exactly one hit + escalation once -----

v2() ->
    {B, C} = seed_card(<<"v2">>),
    seed_worker_lost(C),
    D = death(C, B, ?MARKER_TEXT),
    {exempt_requeue, ?SIG, 1} = ehr_kanban_accounting:record(D, #{}),
    {exempt_requeue, ?SIG, 2} = ehr_kanban_accounting:record(D, #{}),
    case ehr_kanban_accounting:record(D, #{}) of
        {trip, infra_cap, ?SIG} -> ok;
        Other -> throw({fail, "V2 third death " ++ fmt(Other)})
    end,
    expect(card_status(C) =:= blocked, "V2 card not blocked at cap"),
    Gave = events_of(C, gave_up),
    expect(length(Gave) =:= 1, "V2 gave_up != 1"),
    Gave1 = hd(Gave),
    expect(Gave1#kanban_event.sticky =:= true, "V2 gave_up not sticky"),
    P = Gave1#kanban_event.payload,
    expect(maps:get(infra_cap_exceeded, P, false) =:= true,
           "V2 infra_cap_exceeded missing"),
    expect(maps:get(effective_limit, P, undefined) =:= 2,
           "V2 effective_limit != 2"),
    expect(length(counted_of(C)) =:= 1, "V2 counted hits != 1 (exactly one)"),
    expect(length(infra_of(C, ?SIG)) =:= 2, "V2 exempt events != 2"),
    %% escalation: exactly one event + one incidents card, idempotent re-try
    expect(length(events_of(C, infra_cap_escalation)) =:= 1,
           "V2 escalation events != 1"),
    expect(incidents_cards() =:= 1, "V2 incidents cards != 1"),
    expect(incidents_assignee() =:= <<"incident-manager">>,
           "V2 incidents assignee wrong"),
    %% 4th death same window: no duplicate ticket / gave_up
    {trip, infra_cap, ?SIG} = ehr_kanban_accounting:record(D, #{}),
    expect(length(events_of(C, gave_up)) =:= 1, "V2 4th death duplicated gave_up"),
    expect(length(events_of(C, infra_cap_escalation)) =:= 1,
           "V2 4th death duplicated escalation"),
    expect(incidents_cards() =:= 1, "V2 4th death duplicated incidents card"),
    ok.

%% ---- V3a: terminal provider sticky at first occurrence (upstream V3a) ----
%% Label parity restored by the F-1 fix (kanban t_0072e146): upstream V3a IS
%% the terminal-provider case; the pre-fix in-tree guard relabelled it
%% "protocol_violation_guard" and reinterpreted the violation case as
%% counted-as-today -- the exact divergence certified as F-1 by
%% quality-engineer (battery ACC-EHERMES-INFRA-EXEMPT-QE-001 r1 row V3d).

v3a() ->
    {B, C} = seed_card(<<"v3a">>),
    seed_worker_lost(C),
    D = (death(C, B, ?MARKER_TEXT))#{terminal_provider => true},
    expect(ehr_kanban_accounting:classify(D) =:= none,
           "V3a classify exempted terminal provider"),
    {trip, terminal_provider, undefined} = ehr_kanban_accounting:record(D, #{}),
    expect(card_status(C) =:= blocked, "V3a card not blocked"),
    Gave = events_of(C, gave_up),
    Gave1 = hd(Gave),
    expect(length(Gave) =:= 1 andalso Gave1#kanban_event.sticky =:= true,
           "V3a sticky gave_up missing"),
    expect(maps:get(limit_source, Gave1#kanban_event.payload, undefined)
           =:= terminal_provider, "V3a limit_source wrong"),
    ok.

%% ---- V3b: generic crash keeps counting exactly as today ----------------

v3b() ->
    {B, C} = seed_card(<<"v3b">>),
    D0 = death(C, B, <<"plain nonzero exit">>),
    D = D0#{worker_lost_reason => undefined, exit_code => undefined,
            attempt_note => undefined},
    expect(ehr_kanban_accounting:classify(D) =:= none, "V3b classify exempted"),
    {counted, retryable} = ehr_kanban_accounting:record(D, #{}),
    {trip, generic, undefined} = ehr_kanban_accounting:record(D, #{}),
    expect(card_status(C) =:= blocked, "V3b card not blocked at limit 2"),
    Gave = events_of(C, gave_up),
    expect(length(Gave) =:= 1, "V3b gave_up != 1"),
    Gave1 = hd(Gave),
    expect(maps:get(effective_limit, Gave1#kanban_event.payload, undefined)
           =:= 2, "V3b effective_limit != 2"),
    expect(Gave1#kanban_event.sticky =:= false, "V3b gave_up sticky wrong"),
    expect(length(counted_of(C)) =:= 2, "V3b counted != 2"),
    ok.

%% ---- V3c: owner pid mismatch (I-1591 class) NOT exempt -----------------

v3c() ->
    {B, C} = seed_card(<<"v3c">>),
    seed_worker_lost(C),
    D = (death(C, B, ?MARKER_TEXT))#{loss_claim_lock => <<"guardhost:999999">>},
    expect(ehr_kanban_accounting:classify(D) =:= none,
           "V3c exempted across owner restart"),
    {counted, retryable} = ehr_kanban_accounting:record(D, #{}),
    expect(infra_of(C, ?SIG) =:= [], "V3c infra stamp present"),
    ok.

%% ---- V3d: protocol violation below budget keeps the unified counter
%% untouched (certified upstream expectation: test_infra_exempt_guard.py
%% lines 341-358, identical both variants; base bytes lines 1225-1234 +
%% 1259-1271 -- streak < limit -> continue, no _record_task_failure).
%% F-1 landing parity: event kind protocol_violation (upstream event_kind,
%% base bytes line 1109), corrective text on the event payload
%% (last_failure_error parity lines 1225-1234), card stays retryable.

v3d() ->
    {B, C} = seed_card(<<"v3d">>),
    D = (death(C, B, ?MARKER_TEXT))#{protocol_violation => true},
    expect(ehr_kanban_accounting:classify(D) =:= none,
           "V3d classify exempted a protocol violation"),
    case ehr_kanban_accounting:record(D, #{}) of
        {violation_retryable, 1} -> ok;
        Other -> throw({fail, "V3d outcome " ++ fmt(Other)})
    end,
    expect(counted_of(C) =:= [], "V3d unified counter consumed"),
    expect(card_status(C) =:= todo, "V3d card not retryable"),
    expect(events_of(C, gave_up) =:= [], "V3d gave_up emitted below budget"),
    PV = events_of(C, protocol_violation),
    expect(length(PV) =:= 1, "V3d protocol_violation event missing"),
    PV1 = hd(PV),
    P = PV1#kanban_event.payload,
    expect(maps:get(protocol_violation, P, false) =:= true,
           "V3d payload marker missing"),
    expect(maps:get(corrective_error, P, undefined) =:= ?MARKER_TEXT,
           "V3d corrective text missing (last_failure_error parity)"),
    ok.

%% ---- V3e: quota wall never counted (curated pattern, #117009 class) ----

v3e() ->
    {B, C} = seed_card(<<"v3e">>),
    Flags = ehr_kanban_accounting:death_flags(<<"HTTP 429 too many requests">>),
    expect(maps:get(rate_limited, Flags, false) =:= true, "V3e quota miss"),
    %% curated-list trap: open auth stem false-positive class stays excluded
    expect(maps:get(rate_limited,
                     ehr_kanban_accounting:death_flags(<<"authoritative source">>),
                     false) =:= false, "V3e curated trap regressed"),
    D = (death(C, B, <<"HTTP 429 too many requests">>))#{rate_limited => true},
    expect(ehr_kanban_accounting:classify(D) =:= none, "V3e classify exempted"),
    {uncounted, quota_wall} = ehr_kanban_accounting:record(D, #{}),
    expect(counted_of(C) =:= [], "V3e quota wall got counted"),
    ok.

%% ---- V3f: violation streak AT budget -> force_trip sticky with the
%% certified payload keys (upstream base bytes lines 1272-1288:
%% _record_task_failure force_trip=True, failure_limit=violation_limit,
%% event_payload_extra protocol_violations / protocol_violation_limit).

v3f() ->
    {B, C} = seed_card(<<"v3f">>),
    D = (death(C, B, ?MARKER_TEXT))#{protocol_violation => true},
    %% explicit now_ms: deterministic streak-walk ordering (same-ms events
    %% tiebreak on random uuidv7 low bits -- recorded limitation).
    N0 = os:system_time(milli_seconds),
    {violation_retryable, 1} = ehr_kanban_accounting:record(D, #{now_ms => N0}),
    {violation_retryable, 2} = ehr_kanban_accounting:record(D, #{now_ms => N0 + 1}),
    case ehr_kanban_accounting:record(D, #{now_ms => N0 + 2}) of
        {trip, protocol_violation, undefined} -> ok;
        Other -> throw({fail, "V3f third death " ++ fmt(Other)})
    end,
    expect(card_status(C) =:= blocked, "V3f card not blocked at budget"),
    Gave = events_of(C, gave_up),
    expect(length(Gave) =:= 1, "V3f gave_up != 1"),
    G1 = hd(Gave),
    expect(G1#kanban_event.sticky =:= true, "V3f gave_up not sticky"),
    GP = G1#kanban_event.payload,
    expect(maps:get(protocol_violations, GP, undefined) =:= 3,
           "V3f protocol_violations key wrong"),
    expect(maps:get(protocol_violation_limit, GP, undefined) =:= 3,
           "V3f protocol_violation_limit key wrong"),
    expect(maps:get(effective_limit, GP, undefined) =:= 3,
           "V3f effective_limit wrong"),
    expect(maps:get(limit_source, GP, undefined) =:= protocol_violation,
           "V3f limit_source wrong"),
    expect(length(events_of(C, protocol_violation)) =:= 3,
           "V3f violation events != 3"),
    expect(counted_of(C) =:= [], "V3f unified counter consumed"),
    ok.

%% ---- V3g: the violation budget is pre-change accounting -- identical with
%% HERMES_KANBAN_INFRA_EXEMPT=0 and default-on (upstream V3d expectation is
%% identical in both variants; the battery runs it in all four modes).

v3g() ->
    os:putenv("HERMES_KANBAN_INFRA_EXEMPT", "0"),
    try
        {B, C} = seed_card(<<"v3g">>),
        D = (death(C, B, ?MARKER_TEXT))#{protocol_violation => true},
        case ehr_kanban_accounting:record(D, #{}) of
            {violation_retryable, 1} -> ok;
            Other -> throw({fail, "V3g outcome " ++ fmt(Other)})
        end,
        expect(counted_of(C) =:= [],
               "V3g unified counter consumed with switch off"),
        expect(card_status(C) =:= todo, "V3g card not retryable with switch off"),
        expect(events_of(C, gave_up) =:= [], "V3g gave_up with switch off")
    after
        os:putenv("HERMES_KANBAN_INFRA_EXEMPT", "1")
    end,
    ok.

%% ---- V3h: a generic crash between violations breaks the streak (upstream
%% _protocol_violation_streak: any non-violation closed run breaks it), and
%% the unified counter keeps counting exactly as today (M11 untouched).

v3h() ->
    {B, C} = seed_card(<<"v3h">>),
    PV = (death(C, B, ?MARKER_TEXT))#{protocol_violation => true},
    %% explicit now_ms per death: deterministic newest-first ordering for
    %% the streak walk (mixed event kinds make order observable).
    N0 = os:system_time(milli_seconds),
    {violation_retryable, 1} = ehr_kanban_accounting:record(PV, #{now_ms => N0}),
    G = (death(C, B, <<"plain nonzero exit">>))#{worker_lost_reason => undefined,
                                                 exit_code => undefined,
                                                 attempt_note => undefined,
                                                 loss_claim_lock => undefined},
    {counted, retryable} = ehr_kanban_accounting:record(G, #{now_ms => N0 + 1}),
    expect(length(counted_of(C)) =:= 1, "V3h generic death not counted"),
    %% streak walk newest-first INCLUDES the just-written death (upstream
    %% parity): the current violation counts itself -> 1; the generic
    %% crashed event breaks right after, so prior violations do NOT extend
    %% (unbroken it would be 2). 1 < 3 -> retryable.
    {violation_retryable, 1} = ehr_kanban_accounting:record(PV, #{now_ms => N0 + 2}),
    expect(length(counted_of(C)) =:= 1, "V3h unified counter moved"),
    expect(card_status(C) =:= todo, "V3h card not retryable"),
    expect(events_of(C, gave_up) =:= [], "V3h gave_up emitted"),
    expect(length(events_of(C, protocol_violation)) =:= 2,
           "V3h violation events != 2"),
    ok.

%% ---- V4: kill-switch restores pre-change accounting, no redeploy -------

v4() ->
    {B, C} = seed_card(<<"v4">>),
    seed_worker_lost(C),
    D = death(C, B, ?MARKER_TEXT),
    os:putenv("HERMES_KANBAN_INFRA_EXEMPT", "0"),
    try
        expect(ehr_kanban_config:infra_exempt_enabled() =:= false,
               "V4 switch not read"),
        expect(ehr_kanban_accounting:classify(D) =:= none,
               "V4 classify exempted with switch off"),
        {counted, retryable} = ehr_kanban_accounting:record(D, #{}),
        {trip, generic, undefined} = ehr_kanban_accounting:record(D, #{}),
        expect(infra_of(C, ?SIG) =:= [], "V4 infra stamps with switch off"),
        expect(card_status(C) =:= blocked, "V4 card not blocked at limit 2")
    after
        os:putenv("HERMES_KANBAN_INFRA_EXEMPT", "1")
    end,
    %% switch back on: exemption fires again with no redeploy
    {B2, C2} = seed_card(<<"v4b">>),
    seed_worker_lost(C2),
    {exempt_requeue, ?SIG, 1} = ehr_kanban_accounting:record(
        death(C2, B2, ?MARKER_TEXT), #{}),
    ok.

%% ---- V5: infrastructure_cooldown spacing observable post-requeue -------

v5() ->
    {B, C} = seed_card(<<"v5">>),
    seed_worker_lost(C),
    D = death(C, B, ?MARKER_TEXT),
    {exempt_requeue, ?SIG, 1} = ehr_kanban_accounting:record(D, #{}),
    case ehr_kanban_dispatch:respawn_guard(C) of
        {defer, Ms} when is_integer(Ms), Ms > 0 -> ok;
        Other -> throw({fail, "V5 guard " ++ fmt(Other)})
    end,
    %% age the run past cooldown -> guard clears
    [R] = runs_of(C),
    Old = os:system_time(milli_seconds) - 400000,
    _ = ehermes_store:write(kanban_runs, R#kanban_run.id,
                             R#kanban_run{ended_ms = Old}),
    expect(ehr_kanban_dispatch:respawn_guard(C) =:= ok, "V5 guard not cleared"),
    %% spawn_failed outcome also spaced (patch hunk @@ -1588 parity)
    {_, C2} = seed_card(<<"v5b">>),
    Now = os:system_time(milli_seconds),
    SF = #kanban_run{id = ehermes_store:new_id(), card_id = C2,
                     outcome = spawn_failed, claimant = {kanban, node()},
                     claim_lock = ?LOCK, error_text = <<"spawn refusal">>,
                     fingerprint = undefined, infrastructure = true,
                     infra_signature = ?SIG, started_ms = Now, ended_ms = Now,
                     epoch = 1},
    _ = ehermes_store:write(kanban_runs, SF#kanban_run.id, SF),
    expect(ehr_kanban_dispatch:respawn_guard(C2) =/= ok,
           "V5 spawn_failed not spaced"),
    ok.

%% ---- helpers ------------------------------------------------------------

seed_card(Name) ->
    {ok, B} = ehr_kanban:create_board(<<"guard">>),
    {ok, C} = ehr_kanban:create_card(B, Name),
    {B, C}.

seed_worker_lost(C) ->
    E = #kanban_event{id = ehermes_store:new_id(), card_id = C,
                      board_id = undefined, kind = worker_lost,
                      outcome = worker_lost, error_text = <<>>,
                      fingerprint = undefined, infrastructure = false,
                      infra_signature = undefined, infra_ordinal = undefined,
                      sticky = false,
                      payload = #{reason => <<"managed_worker_failed">>},
                      created_ms = os:system_time(milli_seconds), epoch = 1},
    _ = ehermes_store:write(kanban_events, E#kanban_event.id, E),
    ok.

death(C, B, Text) ->
    #{card_id => C, board_id => B, outcome => crashed, error_text => Text,
      claim_lock => ?LOCK, loss_claim_lock => ?LOCK, exit_code => 1,
      attempt_note => <<"managed worker lost: managed_worker_failed (pid 4242)">>}.

events_of(CardId, Kind) ->
    [E || {_K, E} <- ehermes_store:scan(kanban_events),
          element(1, E) =:= kanban_event, E#kanban_event.card_id =:= CardId,
          E#kanban_event.kind =:= Kind].

counted_of(CardId) ->
    [E || E <- events_of(CardId, crashed),
          E#kanban_event.infrastructure =/= true].

infra_of(CardId, Sig) ->
    [E || E <- events_of(CardId, crashed),
          E#kanban_event.infrastructure =:= true,
          E#kanban_event.infra_signature =:= Sig].

runs_of(CardId) ->
    [R || {_K, R} <- ehermes_store:scan(kanban_runs),
          element(1, R) =:= kanban_run, R#kanban_run.card_id =:= CardId].

card_status(C) ->
    {ok, R} = ehermes_store:read(kanban_cards, C),
    R#kanban_card.status.

incidents_cards() ->
    case [B || {_K, B} <- ehermes_store:scan(kanban_boards),
                element(1, B) =:= kanban_board,
                B#kanban_board.slug =:= <<"incidents">>] of
        [B | _] ->
            length([C || {_K, C} <- ehermes_store:scan(kanban_cards),
                         element(1, C) =:= kanban_card,
                         C#kanban_card.board_id =:= B#kanban_board.id]);
        [] -> 0
    end.

incidents_assignee() ->
    case [B || {_K, B} <- ehermes_store:scan(kanban_boards),
                element(1, B) =:= kanban_board,
                B#kanban_board.slug =:= <<"incidents">>] of
        [B | _] ->
            case [C || {_K, C} <- ehermes_store:scan(kanban_cards),
                       element(1, C) =:= kanban_card,
                       C#kanban_card.board_id =:= B#kanban_board.id] of
                [C | _] -> C#kanban_card.assignee;
                [] -> undefined
            end;
        [] -> undefined
    end.

expect(true, _D) -> ok;
expect(false, D) -> throw({fail, D});
expect(Other, D) -> throw({fail, D ++ " (got " ++ fmt(Other) ++ ")"}).

fmt(T) -> io_lib:format("~tp", [T]).