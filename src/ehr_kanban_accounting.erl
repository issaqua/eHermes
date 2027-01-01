%% CHG-2026-1217-02 fold (ADR-0007 M1-M9, M11, M13): dispatch-side
%% infra-failure accounting. Certified semantics only — marker order, cap,
%% guard short-circuits, fingerprint rules and dedupe key are spec-frozen
%% (ADR-0007 §3); nothing re-derived from the upstream patch bytes.
%% All store access rides ehermes_store (ADR-0006 rules 1-7); ids uuidv7
%% via ehermes_store:new_id/0; no DDL uniqueness anywhere (rule 4) — the
%% escalation idempotency mechanism is the claims row in the same
%% transaction as the infra_cap_escalation event (M9).
-module(ehr_kanban_accounting).

-include("ehermes.hrl").

-export([classify/1, record/2, exempt_count/2, escalate/2, owner_pid/1,
         fingerprint/1, infra_loss_markers/0, death_flags/1]).

%% M2: ordered marker set, first-match-wins, exact bytes. Order FROZEN —
%% most-specific first, settle markers last. Never reordered (ADR-0007 §3).
-define(INFRA_LOSS_MARKERS,
        [<<"worker_receipt_timeout">>,
         <<"Failed to refresh session turn lease">>,
         <<"Kanban owner refused: Kanban execution unknown; retained by owner">>,
         <<"EOFError">>,
         <<"TimeoutError">>]).

%% Curated quota/auth blocker pattern (upstream #117009 false-positive class:
%% an open auth\w* stem matched "author"/"authored" in worker prose — the
%% curated alternation is retained verbatim, measured on OTP 29 host).
-define(QUOTA_RE,
        <<"\\b(quota|rate[\\s_\\-]?limit|429|403|auth|authenticat(?:e|es|ed|ing|ion)|authoriz(?:e|es|ed|ing|ation)|authoris(?:e|es|ed|ing|ation)|authz|unauthorized|forbidden|billing|subscription|access[\\s_]denied|permission[\\s_]denied|invalid[\\s_]api[\\s_]key)\\b">>).

-define(INFRA_EXEMPT_CAP, 2).        %% M7: ruling-fixed attribute, NOT config
-define(GENERIC_LIMIT, 2).           %% M11: upstream DEFAULT_FAILURE_LIMIT
-define(SYSTEMIC_FP_MIN, 3).         %% M11: >=3 identical fingerprints
-define(SYSTEMIC_STICKY_LIMIT, 1).   %% M11: systemic sticky limit
-define(WINDOW_MS, 3600000).         %% M9: 60-min dedupe bucket
-define(CORROBORATION_MS, 60000).    %% M4: telemetry ±60 s
-define(INCIDENTS_SLUG, <<"incidents">>).
-define(INCIDENT_ASSIGNEE, <<"incident-manager">>).
-define(MANAGED_WORKER_FAILED, <<"managed_worker_failed">>).
-define(ATTEMPT_NOTE_PREFIX, <<"managed worker lost: managed_worker_failed">>).
-define(PROTOCOL_VIOLATION_TEXT, <<"protocol violation">>).
%% F-1 fold (ADR-0007 §7 change request; kanban t_0072e146): certified
%% violation-only streak budget. Limit MEASURED from pinned base bytes
%% /opt/hermes/hermes_cli/kanban_db_dispatch.py line 937
%% (_PROTOCOL_VIOLATION_FAILURE_LIMIT = 3; sha256 a6a29f18...); scan cap
%% parity line 940 (_PROTOCOL_VIOLATION_SCAN_LIMIT = 50). Per-task
%% max_retries override OUT OF SCOPE (eHermes kanban_card has no such
%% column -- recorded as follow-up, not folded silently).
-define(PROTOCOL_VIOLATION_LIMIT, 3).
-define(PROTOCOL_VIOLATION_SCAN_LIMIT, 50).

-type signature() :: binary().
-type death() :: #{card_id := binary(),
                   board_id => binary(),
                   run_id => binary(),
                   outcome => atom(),
                   error_text => binary(),
                   claim_lock => binary() | undefined,
                   loss_claim_lock => binary() | undefined,
                   protocol_violation => boolean(),
                   terminal_provider => boolean(),
                   rate_limited => boolean(),
                   exit_code => integer() | undefined,
                   attempt_note => binary() | undefined,
                   worker_lost_reason => binary() | undefined,
                   %% present after the classify match stamps the signature
                   %% onto the death map for the escalation path
                   infra_signature => binary() | undefined}.
-type death_outcome() :: {exempt_requeue, signature(), pos_integer()}
                       | {trip, atom(), signature() | undefined}
                       | {uncounted, quota_wall}
                       | {counted, retryable}
                       %% F-1 fold: below-budget violation -- unified counter
                       %% untouched, card retryable (upstream status stays
                       %% ready); payload carries the violation streak count.
                       | {violation_retryable, pos_integer()}
                       | {error, term()}.

-spec classify(death()) -> {ok, signature()} | none.
classify(Death) ->
    case ehr_kanban_config:infra_exempt_enabled() of
        false ->
            none;                                   %% M10 kill-switch
        true ->
            case maps:get(protocol_violation, Death, false)
                 orelse maps:get(terminal_provider, Death, false)
                 orelse maps:get(rate_limited, Death, false) of
                true ->
                    none;                           %% M5 pre-check guards
                false ->
                    Text = maps:get(error_text, Death, <<>>),
                    case s1_holds(Death) of
                        false -> none;
                        true ->
                            case s2_marker(Text) of
                                none -> none;
                                {ok, Marker} ->
                                    case s3_holds(Death) of
                                        true ->
                                            {ok, <<"infra:", Marker/binary>>};
                                        false -> none
                                    end
                            end
                    end
            end
    end.

-spec record(death(), map()) -> death_outcome().
record(Death, Ctx) ->
    try
        Now0 = maps:get(now_ms, Ctx, os:system_time(milli_seconds)),
        Now = case Now0 of
                  N when is_integer(N), N > 0 -> N;
                  _ -> 1
              end,
        CardId = maps:get(card_id, Death),
        Text = maps:get(error_text, Death, <<>>),
        FP = fingerprint(Text),
        RunId = maps:get(run_id, Death, ehermes_store:new_id()),
        case classify(Death) of
            {ok, Sig} -> exempt_or_cap(Death, Ctx, RunId, Text, FP, Sig,
                                       Now, CardId);
            none -> default_branch(Death, Ctx, RunId, Text, FP, Now, CardId)
        end
    catch
        E:R -> {error, {accounting_failed, E, R}}
    end.

-spec exempt_count(binary(), signature()) -> non_neg_integer().
exempt_count(CardId, Sig) ->
    length([E || {_K, E} <- safe_scan(kanban_events),
                 event_of(E),
                 element(1, E) =:= kanban_event,
                 E#kanban_event.card_id =:= CardId,
                 E#kanban_event.kind =:= crashed,
                 E#kanban_event.infrastructure =:= true,
                 E#kanban_event.infra_signature =:= Sig]).

-spec escalate(death(), pos_integer()) ->
    ok | already_escalated | {error, term()}.
escalate(Death, Now) ->
    try
        CardId = maps:get(card_id, Death),
        Sig = maps:get(infra_signature, Death, undefined),
        Window = integer_to_binary(Now div ?WINDOW_MS),
        %% M9 idempotency key: per card per 60-min window, binary shape so
        %% it satisfies the claim_write(binary(), ...) contract (rule 4: no
        %% DDL uniqueness — the claims row IS the dedupe mechanism).
        ClaimId = <<"infra-requeue-cap-", CardId/binary, "-", Window/binary>>,
        EscId = ehermes_store:new_id(),
        Ev = #kanban_event{id = EscId, card_id = CardId,
                           board_id = maps:get(board_id, Death, undefined),
                           kind = infra_cap_escalation,
                           outcome = infra_cap_escalation,
                           error_text = <<>>, fingerprint = undefined,
                           infrastructure = false, infra_signature = Sig,
                           infra_ordinal = undefined, sticky = false,
                           payload = #{signature => Sig, cap => ?INFRA_EXEMPT_CAP,
                                       window => Window},
                           created_ms = Now, epoch = current_epoch_safe()},
        case ehermes_store:claim_write(ClaimId, kanban_events, {EscId, Ev}) of
            ok ->
                _ = mint_incident_card(CardId, Sig, Now),
                ok;
            {error, claim_conflict} ->
                already_escalated;   %% M9: same window key, exactly once
            {error, R} ->
                {error, R}
        end
    catch
        %% M9: best-effort — never raises into accounting.
        E:Reason -> {error, {escalation_failed, E, Reason}}
    end.

-spec owner_pid(binary() | undefined) -> integer() | undefined.
owner_pid(undefined) -> undefined;
owner_pid(Lock) when is_binary(Lock) ->
    %% M3: regex :(\d+)$ on claim_lock (host:pid shape). re:run options are
    %% broken on this OTP-29 host build (measured 2027-01-01); the option-less
    %% form works and returns {match, [{whole},{capture-group},...]} — the
    %% capture group is the pid digits.
    case re:run(Lock, <<":(\\d+)$">>, []) of
        {match, [{_FS, _FL}, {GS, GL}]} when GS >= 0, GL > 0,
                                             GS + GL =< byte_size(Lock) ->
            Digits = binary:part(Lock, GS, GL),
            try binary_to_integer(Digits) of
                N when N > 0 -> N;
                _ -> undefined
            catch
                error:_ -> undefined
            end;
        _ -> undefined
    end.

-spec fingerprint(binary()) -> binary().
fingerprint(Text) when is_binary(Text) ->
    %% Upstream _error_fingerprint parity: pid digits -> N, >=10-digit runs
    %% -> <TS>, lowercase, strip, first 80 bytes. re:replace measured OK on
    %% this host with [global, {return,binary}].
    T1 = re:replace(Text, <<"\\bpid \\d+\\b">>, <<"pid N">>,
                    [global, {return, binary}]),
    T2 = re:replace(T1, <<"\\b\\d{10,}\\b">>, <<"<TS>">>,
                    [global, {return, binary}]),
    T3 = list_to_binary(string:lowercase(binary_to_list(T2))),
    T4 = string:trim(T3),
    case byte_size(T4) of
        N when N > 80 -> binary:part(T4, 0, 80);
        _ -> T4
    end;
fingerprint(_) -> <<>>.

-spec infra_loss_markers() -> [binary()].
infra_loss_markers() -> ?INFRA_LOSS_MARKERS.

-spec death_flags(binary()) -> #{protocol_violation => boolean(),
                                 rate_limited => boolean()}.
death_flags(Text) ->
    #{protocol_violation =>
          binary:match(Text, ?PROTOCOL_VIOLATION_TEXT) =/= nomatch,
      rate_limited =>
          case re:run(Text, ?QUOTA_RE, [caseless]) of
              {match, _} -> true;
              nomatch -> false
          end}.

%% ---- internals ----------------------------------------------------------

s1_holds(Death) ->
    %% M1: worker_lost reason managed_worker_failed, and/or paired crashed
    %% exit_code=1 + attempt_note prefix. Direct evidence fields first,
    %% then append-only kanban_events rows for the card (spec: classify
    %% reads kanban_events rows for the dead run).
    case maps:get(worker_lost_reason, Death, undefined) of
        ?MANAGED_WORKER_FAILED -> true;
        _ ->
            case crashed_pair(Death) of
                true -> true;
                false -> events_s1(Death)
            end
    end.

crashed_pair(Death) ->
    maps:get(outcome, Death, undefined) =:= crashed
        andalso maps:get(exit_code, Death, undefined) =:= 1
        andalso note_prefix(maps:get(attempt_note, Death, undefined)).

note_prefix(undefined) -> false;
note_prefix(Note) when is_binary(Note) ->
    binary:part(Note, 0, min(byte_size(?ATTEMPT_NOTE_PREFIX),
                             byte_size(Note))) =:= ?ATTEMPT_NOTE_PREFIX
        andalso byte_size(Note) >= byte_size(?ATTEMPT_NOTE_PREFIX);
note_prefix(_) -> false.

events_s1(Death) ->
    CardId = maps:get(card_id, Death),
    lists:any(fun({_K, E}) ->
        case event_of(E) andalso element(1, E) =:= kanban_event
             andalso E#kanban_event.card_id =:= CardId of
            true ->
                case E#kanban_event.kind of
                    worker_lost ->
                        payload_reason(E#kanban_event.payload)
                            =:= ?MANAGED_WORKER_FAILED;
                    crashed ->
                        P = E#kanban_event.payload,
                        maps:get(exit_code, P, undefined) =:= 1
                            andalso note_prefix(maps:get(attempt_note, P,
                                                         undefined));
                    _ -> false
                end;
            false -> false
        end
    end, safe_scan(kanban_events)).

payload_reason(undefined) -> undefined;
payload_reason(P) when is_map(P) -> maps:get(reason, P, undefined);
payload_reason(_) -> undefined.

s2_marker(Text) ->
    lists:foldl(fun(_M, Acc) when Acc =/= none -> Acc;
                (M, none) ->
                    case binary:match(Text, M) of
                        nomatch -> none;
                        _ -> {ok, M}
                    end
                end, none, ?INFRA_LOSS_MARKERS).

s3_holds(Death) ->
    %% M3: owner pid stable claim->loss; mismatch -> counted (excludes the
    %% I-1591 post-restart class). Missing lock on either side -> counted.
    Pid = owner_pid(maps:get(claim_lock, Death, undefined)),
    LossPid = owner_pid(maps:get(loss_claim_lock, Death, undefined)),
    Pid =/= undefined andalso Pid =:= LossPid.

exempt_or_cap(Death, Ctx, RunId, Text, FP, Sig, Now, CardId) ->
    Ord = exempt_count(CardId, Sig) + 1,
    Base = Death#{infra_signature => Sig},
    if
        Ord > ?INFRA_EXEMPT_CAP ->
            cap_branch(Base, Ctx, RunId, Text, FP, Sig, Ord, Now, CardId);
        true ->
            _ = write_run(RunId, CardId, Text, FP, true, Sig, Now,
                          maps:get(outcome, Death, crashed),
                          maps:get(claim_lock, Death, undefined),
                          maps:get(claimant, Death, {kanban, node()})),
            _ = write_event(crashed, Base, RunId, Text, FP, true, Sig, Ord,
                            false, #{corroboration => corroborate(Now)}, Now),
            {exempt_requeue, Sig, Ord}
    end.

cap_branch(Base, _Ctx, RunId, Text, FP, Sig, Ord, Now, CardId) ->
    %% M7: force-trip independent of effective limit; exactly one counted
    %% hit + one sticky gave_up per card window (status-gated), escalation
    %% best-effort with claims-row idempotency (M9).
    case card_status(CardId) of
        blocked ->
            %% already blocked: no second gave_up; escalation dedupes on key.
            _ = escalate(Base#{infra_signature => Sig}, Now),
            {trip, infra_cap, Sig};
        _ ->
            CountedBase = Base#{protocol_violation => false},
            _ = write_run(RunId, CardId, Text, FP, false, Sig, Now,
                          maps:get(outcome, Base, crashed),
                          maps:get(claim_lock, Base, undefined),
                          maps:get(claimant, Base, {kanban, node()})),
            _ = write_event(crashed, CountedBase, RunId, Text, FP, false,
                            Sig, Ord, true,
                            #{infra_cap_exceeded => true,
                              effective_limit => ?INFRA_EXEMPT_CAP,
                              limit_source => infra_cap}, Now),
            _ = write_event(gave_up, CountedBase, RunId, Text, FP, false,
                            Sig, Ord, true,
                            #{infra_cap_exceeded => true,
                              effective_limit => ?INFRA_EXEMPT_CAP,
                              limit_source => infra_cap}, Now),
            _ = move_blocked(CardId),
            _ = escalate(Base#{infra_signature => Sig}, Now),
            {trip, infra_cap, Sig}
    end.

default_branch(Death, _Ctx, RunId, Text, FP, Now, CardId) ->
    case maps:get(rate_limited, Death, false) of
        true ->
            %% M11: quota walls never counted; card behaviour as today.
            _ = write_run(RunId, CardId, Text, FP, false, undefined, Now,
                          maps:get(outcome, Death, crashed),
                          maps:get(claim_lock, Death, undefined),
                          maps:get(claimant, Death, {kanban, node()})),
            {uncounted, quota_wall};
        false ->
            case maps:get(protocol_violation, Death, false) of
                true ->
                    %% F-1 fold (ADR-0007 §7 change request; certified upstream
                    %% V3d): protocol violations live on their own bounded
                    %% violation-only streak budget, checked FIRST in upstream
                    %% _account_crashes (base bytes lines 1259-1288). Must not
                    %% consume the unified counter (M11 generic path below is
                    %% untouched for every other death kind).
                    violation_branch(Death, RunId, Text, FP, Now, CardId);
                false ->
                    case maps:get(terminal_provider, Death, false) of
                        true ->
                            %% M11: terminal provider sticky at first occurrence.
                            _ = write_run(RunId, CardId, Text, FP, false, undefined, Now,
                                          maps:get(outcome, Death, crashed),
                                          maps:get(claim_lock, Death, undefined),
                                          maps:get(claimant, Death, {kanban, node()})),
                            _ = write_event(crashed, Death, RunId, Text, FP, false,
                                            undefined, undefined, true,
                                            #{limit_source => terminal_provider},
                                            Now),
                            _ = write_event(gave_up, Death, RunId, Text, FP, false,
                                            undefined, undefined, true,
                                            #{effective_limit => 1,
                                              limit_source => terminal_provider},
                                            Now),
                            _ = move_blocked(CardId),
                            {trip, terminal_provider, undefined};
                        false ->
                            generic_count(Death, RunId, Text, FP, Now, CardId)
                    end
            end
    end.

%% ---- F-1 violation-only streak budget (ADR-0007 §7 change request) ------

-spec violation_streak(binary()) -> non_neg_integer().
violation_streak(CardId) ->
    %% Event-derived trailing streak: same append-only kanban_events scan
    %% discipline as counted_count/fp_count (ADR-0006 rule 4 -- no DDL
    %% uniqueness anywhere). Upstream parity (_protocol_violation_streak,
    %% base bytes lines 943-970): newest-first walk INCLUDING the death just
    %% written, rate_limited neutral, any other event breaks the streak,
    %% scan capped at ?PROTOCOL_VIOLATION_SCAN_LIMIT. Ordering created_ms
    %% desc with id desc tiebreak; same-millisecond collisions are unordered
    %% (uuidv7 low bits are random) -- certified case set is collision-free;
    %% recorded as follow-up if material.
    Events = [E || {_K, E} <- safe_scan(kanban_events),
                    event_of(E),
                    element(1, E) =:= kanban_event,
                    E#kanban_event.card_id =:= CardId],
    Sorted = lists:sort(fun(A, B) -> streak_key(A) >= streak_key(B) end,
                         Events),
    streak_walk(lists:sublist(Sorted, 1, ?PROTOCOL_VIOLATION_SCAN_LIMIT), 0).

streak_key(E) ->
    CM = case E#kanban_event.created_ms of
             N when is_integer(N) -> N;
             _ -> 0
         end,
    {CM, E#kanban_event.id}.

streak_walk([E | Rest], Acc) ->
    case E#kanban_event.kind of
        protocol_violation -> streak_walk(Rest, Acc + 1);
        rate_limited -> streak_walk(Rest, Acc);   %% neutral: upstream parity
        _ -> Acc                                  %% any other event breaks
    end;
streak_walk([], Acc) -> Acc.

violation_branch(Death, RunId, Text, FP, Now, CardId) ->
    %% Upstream order parity: run + event written FIRST (detect_crashed_
    %% workers lines 1208-1214), then the streak walk includes the just-
    %% written death. Event kind protocol_violation -- upstream event_kind
    %% parity (base bytes line 1109: _DeadWorker(..., "protocol_violation",
    %% ...)) -- which keeps the death out of every crashed-based counter
    %% (counted_count, fp_count, battery counted(C)) without touching any
    %% filter: M1-M13 semantics untouched. Below budget: unified counter
    %% untouched, card retryable, corrective text rides the event payload
    %% (last_failure_error parity lines 1225-1234; kanban_card has no
    %% last_failure_error column). At/over budget: force_trip sticky gave_up
    %% carrying protocol_violations / protocol_violation_limit keys (lines
    %% 1272-1288); card blocked, breaker never auto-resumes it.
    _ = write_run(RunId, CardId, Text, FP, false, undefined, Now,
                  maps:get(outcome, Death, crashed),
                  maps:get(claim_lock, Death, undefined),
                  maps:get(claimant, Death, {kanban, node()})),
    _ = write_event(protocol_violation, Death, RunId, Text, FP, false,
                    undefined, undefined, false,
                    #{protocol_violation => true,
                      exit_code => maps:get(exit_code, Death, undefined),
                      corrective_error => Text},
                    Now),
    Streak = violation_streak(CardId),
    Limit = ?PROTOCOL_VIOLATION_LIMIT,
    case Streak < Limit of
        true ->
            %% Below budget: no _record_task_failure equivalent -- must not
            %% consume the unified budget; card stays retryable.
            {violation_retryable, Streak};
        false ->
            _ = write_event(gave_up, Death, RunId, Text, FP, false,
                            undefined, undefined, true,
                            #{protocol_violations => Streak,
                              protocol_violation_limit => Limit,
                              effective_limit => Limit,
                              limit_source => protocol_violation,
                              trigger_outcome => crashed},
                            Now),
            _ = move_blocked(CardId),
            {trip, protocol_violation, undefined}
    end.

generic_count(Death, RunId, Text, FP, Now, CardId) ->
    DeathsBefore = counted_count(CardId),
    FpBefore = fp_count(CardId, FP),
    Systemic = FpBefore + 1 >= ?SYSTEMIC_FP_MIN,
    Limit = case Systemic of
                true -> ?SYSTEMIC_STICKY_LIMIT;
                false -> ?GENERIC_LIMIT
            end,
    Source = case Systemic of
                 true -> systemic;
                 false -> generic
             end,
    _ = write_run(RunId, CardId, Text, FP, false, undefined, Now,
                  maps:get(outcome, Death, crashed),
                  maps:get(claim_lock, Death, undefined),
                  maps:get(claimant, Death, {kanban, node()})),
    _ = write_event(crashed, Death, RunId, Text, FP, false, undefined,
                    undefined, Systemic, #{limit_source => Source}, Now),
    case DeathsBefore + 1 >= Limit of
        true ->
            _ = write_event(gave_up, Death, RunId, Text, FP, false,
                            undefined, undefined, Systemic,
                            #{effective_limit => Limit, limit_source => Source},
                            Now),
            _ = move_blocked(CardId),
            {trip, Source, undefined};
        false ->
            {counted, retryable}
    end.

counted_count(CardId) ->
    length([E || {_K, E} <- safe_scan(kanban_events),
                 element(1, E) =:= kanban_event,
                 E#kanban_event.card_id =:= CardId,
                 E#kanban_event.kind =:= crashed,
                 E#kanban_event.infrastructure =/= true]).

fp_count(CardId, FP) ->
    length([E || {_K, E} <- safe_scan(kanban_events),
                 element(1, E) =:= kanban_event,
                 E#kanban_event.card_id =:= CardId,
                 E#kanban_event.kind =:= crashed,
                 E#kanban_event.infrastructure =/= true,
                 E#kanban_event.fingerprint =:= FP]).

write_run(RunId, CardId, Text, FP, Infra, Sig, Now, Outcome, Lock,
          Claimant) ->
    R = #kanban_run{id = RunId, card_id = CardId, outcome = Outcome,
                    claimant = Claimant, claim_lock = Lock, error_text = Text,
                    fingerprint = FP, infrastructure = Infra,
                    infra_signature = Sig,
                    started_ms = Now, ended_ms = Now,
                    epoch = current_epoch_safe()},
    ehermes_store:write(kanban_runs, RunId, R).

write_event(Kind, Death, _RunId, Text, FP, Infra, Sig, Ord, Sticky, Payload,
            Now) ->
    E = #kanban_event{id = ehermes_store:new_id(),
                      card_id = maps:get(card_id, Death),
                      board_id = maps:get(board_id, Death, undefined),
                      kind = Kind, outcome = Kind, error_text = Text,
                      fingerprint = FP, infrastructure = Infra,
                      infra_signature = Sig, infra_ordinal = Ord,
                      sticky = Sticky, payload = Payload, created_ms = Now,
                      epoch = current_epoch_safe()},
    ehermes_store:write(kanban_events, E#kanban_event.id, E).

move_blocked(CardId) -> ehr_kanban:move_card(CardId, blocked).

card_status(CardId) ->
    case ehermes_store:read(kanban_cards, CardId) of
        {ok, C} when element(1, C) =:= kanban_card -> C#kanban_card.status;
        _ -> unknown
    end.

corroborate(Now) ->
    %% M4/S4: telemetry ±60 s corroboration — evidence only, never required.
    try
        lists:any(fun({_K, T}) ->
            element(1, T) =:= telemetry
                andalso is_integer(T#telemetry.ts_ms)
                andalso abs(T#telemetry.ts_ms - Now) =< ?CORROBORATION_MS
        end, safe_scan(telemetry))
    catch
        _:_ -> false
    end.

safe_scan(Table) ->
    %% Defensive: accounting must never raise into dispatch (M9 best-effort).
    try ehermes_store:scan(Table) of
        L -> L
    catch
        _:_ -> []
    end.

%% M9: incidents-board ticket mint — best-effort, never raises into
%% accounting; idempotency rides the claims row written with the
%% infra_cap_escalation event in the same transaction.
-spec mint_incident_card(binary(), signature() | undefined, pos_integer()) ->
    ok | {error, term()}.
mint_incident_card(CardId, _Sig, _Now) ->
    try
        case incidents_board() of
            {ok, BoardId} ->
                mint_on_board(CardId, BoardId);
            none ->
                case ehr_kanban:create_board(?INCIDENTS_SLUG) of
                    {ok, BoardId} -> mint_on_board(CardId, BoardId);
                    {error, R} -> {error, {board_failed, R}}
                end
        end
    catch
        _:Reason -> {error, {mint_failed, Reason}}
    end.

-spec mint_on_board(binary(), binary()) -> ok | {error, term()}.
mint_on_board(CardId, BoardId) ->
    Title = <<"Infra requeue cap: ", CardId/binary>>,
    case ehr_kanban:create_card(BoardId, Title) of
        {ok, TicketId} ->
            case ehermes_store:read(kanban_cards, TicketId) of
                {ok, C} when element(1, C) =:= kanban_card ->
                    C2 = C#kanban_card{assignee = ?INCIDENT_ASSIGNEE,
                                       version = C#kanban_card.version + 1},
                    _ = ehermes_store:write(kanban_cards, TicketId, C2),
                    ok;
                _ ->
                    ok
            end;
        {error, R} ->
            {error, R}
    end.

-spec incidents_board() -> {ok, binary()} | none.
incidents_board() ->
    case [B || {_K, B} <- safe_scan(kanban_boards),
                element(1, B) =:= kanban_board,
                B#kanban_board.slug =:= ?INCIDENTS_SLUG] of
        [B | _] -> {ok, B#kanban_board.id};
        [] -> none
    end.

current_epoch_safe() ->
    %% M11: read-only epoch probe for the incident card stamp; never fences
    %% (fence/1 takes a reason binary, not an epoch). Same pattern as
    %% ehr_session_worker:current_epoch_safe/0.
    try ehermes_store:current_epoch() of
        E when is_integer(E) -> E
    catch
        _E:_C -> 1
    end.

event_of(X) -> is_record(X, kanban_event).