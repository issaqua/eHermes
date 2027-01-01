-module(ehr_gateway).
-behaviour(gen_server).

-include("ehermes.hrl").

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         set_status/1, get_status/1, connect/1, list_channels/0,
         ingest/2, ingest/3]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ehr_gateway}, ?MODULE, [], []).

-spec init(list()) -> {ok, map()}.
init([]) ->
    ChTab = ets:new(ehr_channel_registry, [named_table, set, public]),
    SessTab = ets:new(ehr_gateway_sessions, [named_table, set, public]),
    {ok, #{channel_tab => ChTab, session_tab => SessTab}}.

-spec set_status(binary()) -> {ok, non_neg_integer()} | {error, term()}.
set_status(Profile) ->
    Row = #gateway_status{profile = Profile,
                          stamp = os:system_time(second),
                          node = node(),
                          updated_ms = os:system_time(milli_seconds)},
    ehermes_store:write(gateway_status, Profile, Row).

-spec get_status(binary()) -> {ok, term()} | {error, not_found}.
get_status(Profile) ->
    ehermes_store:read(gateway_status, Profile).

-spec connect(module()) -> ok | {error, term()}.
connect(Mod) when is_atom(Mod) ->
    gen_server:call(ehr_gateway, {connect, Mod});
connect(_) ->
    {error, bad_module}.

-spec list_channels() -> [module()].
list_channels() ->
    [M || {M, _} <- ets:tab2list(ehr_channel_registry)].

%% Ingress prompt path (gateway surface): resolve/start the session for the
%% profile, run one agent-core turn via ehr_session_worker:prompt, stamp the
%% gateway status row, and route the reply through the registered channel
%% module when the envelope names one (channels surface hook). Envelope keys:
%% prompt | messages, model, session_id, channel, meta. The call is
%% synchronous: one gateway serializes admissions in v1 (sessions are the
%% concurrency unit); callers pass timeout_ms.
-spec ingest(binary(), map()) -> {ok, map()} | {error, term()}.
ingest(Profile, Envelope) ->
    ingest(Profile, Envelope, #{}).

-spec ingest(binary(), map(), map()) -> {ok, map()} | {error, term()}.
ingest(Profile, Envelope, Opts)
        when is_binary(Profile), is_map(Envelope), is_map(Opts) ->
    Timeout = maps:get(timeout_ms, Opts, 180000),
    gen_server:call(ehr_gateway, {ingest, Profile, Envelope}, Timeout).

-spec handle_call(term(), term(), map()) -> {reply, term(), map()}.
handle_call({connect, Mod}, _From, State) ->
    Tab = maps:get(channel_tab, State),
    case check_channel_mod(Mod) of
        ok ->
            true = ets:insert(Tab, {Mod, Mod}),
            {reply, ok, State};
        {error, R} ->
            {reply, {error, R}, State}
    end;
handle_call({ingest, Profile, Envelope}, _From, State) ->
    do_ingest(Profile, Envelope, State);
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_call}, State}.

%% CHG-2026-1216-01 Q1 fold (spec t_fa98aff8 §4 R1-R8; kanban t_851fee46):
%% the prompt-receipt seam (do_ingest) carries the certified receipt-timeout
%% semantics upstream turn_facade_lease.py::refresh_tick proved over
%% 793 unanswered receipts / 7 d: an unanswered prompt receipt proves the
%% request was SENT and went UNANSWERED — it says nothing about lease
%% ownership, so it is retryable within lease headroom (R2 gate:
%% E + S + M < B, fixed slice, no backoff/jitter per R4), NOT a hard turn
%% interrupt. Proven loss (epoch fence on the session row, or dead session
%% at the seam — R3/R5-I1) stays terminal and is NEVER retried (guard C3).
%% Unclassifiable failures fail closed into the pre-existing
%% session_call_failed shape byte-for-byte + S5 (R3; census continuity).
%% Telemetry (R6/R7): one span per attempt at this single chokepoint
%% (ehr_exec campaign facade + kanban run_prompt hook both enter here),
%% probe start idempotent, original error returned unchanged (I3).
do_ingest(Profile, Envelope, State) ->
    #{session_tab := ST, channel_tab := CT} = State,
    SessionId = session_id_of(Envelope),
    case resolve_session(ST, Profile, SessionId) of
        {ok, Pid} ->
            Messages = envelope_messages(Envelope),
            CallOpts = call_opts(Envelope),
            Budget = budget_ms(CallOpts),
            case receipt_turn(Pid, Messages, CallOpts, Budget, SessionId) of
                {ok, Result} ->
                    _ = set_status(Profile),
                    ChannelOutcome = channel_outcome(CT, Profile, Envelope,
                                                     Result),
                    Ingress = #{profile => Profile, session_id => SessionId,
                                channel_outcome => ChannelOutcome},
                    {reply, {ok, Result#{ingress => Ingress}}, State};
                {error, R} ->
                    {reply, {error, R}, State}
            end;
        {error, R} ->
            {reply, {error, {session_start_failed, R}}, State}
    end.

%% R6 order: (1) start lag probe idempotent; (2) monotonic start;
%% (3) prompt call with the R2/R3 retry chain; (4) one span per attempt;
%% (5) original error returned unchanged. The wrapper never changes an
%% outcome (upstream docstring contract).
-spec receipt_turn(pid(), [map()], map(), pos_integer(), binary())
    -> {ok, map()} | {error, term()}.
receipt_turn(Pid, Messages, CallOpts, Budget, SessionId) ->
    _ = ehr_receipt_telemetry:start_probe(),
    T0 = erlang:monotonic_time(milli_seconds),
    receipt_attempt(Pid, Messages, CallOpts, Budget, T0, SessionId, 1).

receipt_attempt(Pid, Messages, CallOpts, Budget, T0, SessionId, Attempt) ->
    %% R2 attempt timeout: every attempt runs with min(S, B) — upstream's
    %% bounded reply wait is likewise not the TTL itself.
    CallTimeout = erlang:min(ehr_receipt_timeout:slice_ms(), Budget),
    TryOpts = CallOpts#{timeout_ms => CallTimeout},
    TStart = erlang:monotonic_time(milli_seconds),
    case prompt_call(Pid, Messages, TryOpts) of
        {ok, Result} ->
            _ = ehr_receipt_telemetry:record_span(SessionId, ok,
                                                  elapsed_s(TStart), null),
            {ok, Result};
        %% Value error from the callee (provider/model/floor refusal,
        %% unknown_call): never the prompt-seam timeout shape — passed
        %% through unchanged, never retried at this seam (C6 analogue:
        %% generic timeouts fail closed; classification is NOT widened).
        {error, R} ->
            _ = ehr_receipt_telemetry:record_span(SessionId, error,
                                                  elapsed_s(TStart), R),
            {error, R};
        {exit, E, C} ->
            classify_seam_exit(E, C, Pid, Messages, CallOpts, Budget, T0,
                                SessionId, Attempt, elapsed_s(TStart))
    end.

classify_seam_exit(E, C, Pid, Messages, CallOpts, Budget, T0, SessionId,
                    Attempt, ElapsedS) ->
    _ = ehr_receipt_telemetry:record_span(SessionId, error, ElapsedS, E),
    %% OTP-29 measured (q_probe_deadcall 2027-01-01): a seam exit arrives as
    %% a bare exit SIGNAL — catch E:C binds E=exit, C=Reason. The seam-shape
    %% predicates classify the REASON, not the signal wrapper; the pre-existing
    %% {session_call_failed, E, C} reply shape keeps the raw pair byte-for-byte.
    Reason = case E of
                 exit -> C;
                 _ -> E
             end,
    case ehr_receipt_timeout:is_prompt_receipt_timeout_exit(Reason, Pid) of
        true ->
            receipt_timeout_branch(Pid, Messages, CallOpts, Budget, T0,
                                    SessionId, Attempt);
        false ->
            case is_prompt_dead_exit(Reason, Pid) of
                true ->
                    %% R3 dead-session clause: noproc at the prompt seam is
                    %% an unresolvable session — terminal proven loss,
                    %% never retried (measured on OTP 29: dead plain-process
                    %% call exits {noproc,{gen_server,call,[Pid,Msg,T]}}
                    %% in 0 ms; q_probe_deadcall 2027-01-01).
                    log_receipt_s4(SessionId),
                    {error, {proven_lease_loss, SessionId}};
                false ->
                    %% R3 unclassifiable terminal: pre-existing shape
                    %% preserved byte-for-byte + S5 (C5 analogue; the
                    %% INFRA_LOSS_MARKERS census marker wording must not
                    %% drift — sibling fold ADR-0007 M2 composition note).
                    log_receipt_s5(SessionId),
                    {error, {session_call_failed, E, C}}
            end
    end.

%% Measured seam shapes (q_probe_deadcall, OTP 29 build, 2027-01-01):
%% crash-on-message -> {guard_boom,{gen_server,call,[Pid,{prompt,..},T]}};
%% dead callee      -> {noproc,{gen_server,call,[Pid,{prompt,..},T]}}.
%% Only the {timeout,...} shape is receipt-classified (R1 seam binding);
%% the noproc shape is the dead-session proven-loss proof (R3).
-spec is_prompt_dead_exit(term(), pid()) -> boolean().
is_prompt_dead_exit({noproc, {gen_server, call, [Pid, {prompt, _, _}, _]}}, Pid) ->
    true;
is_prompt_dead_exit(_, _) ->
    false.

%% R5-I1 before every retry decision: proven loss first (fence proof,
%% never retried — guard C3), then the R2 headroom gate. G3 guard pins the
%% ordering: the gate holds (4000 < 8000) but the fence check must fire
%% before the first retry.
-spec receipt_timeout_branch(pid(), [map()], map(), pos_integer(),
                               non_neg_integer(), binary(), pos_integer())
    -> {ok, map()} | {error, term()}.
receipt_timeout_branch(Pid, Messages, CallOpts, Budget, T0, SessionId, Attempt) ->
    case proven_lease_loss(SessionId, Pid) of
        true ->
            log_receipt_s4(SessionId),
            {error, {proven_lease_loss, SessionId}};
        false ->
            ElapsedMs = erlang:monotonic_time(milli_seconds) - T0,
            case ehr_receipt_timeout:retry_allowed(ElapsedMs,
                                                   ehr_receipt_timeout:slice_ms(),
                                                   ehr_receipt_timeout:margin_ms(),
                                                   Budget) of
                true ->
                    %% R4 fixed-slice discipline: attempt k+1 starts
                    %% immediately at its own min(S,B) timeout; the gate
                    %% reads elapsed-since-FIRST-start (synchronous analogue
                    %% of upstream "next scheduled tick at now + interval").
                    log_receipt_s1(SessionId),
                    receipt_attempt(Pid, Messages, CallOpts, Budget, T0,
                                    SessionId, Attempt + 1);
                false ->
                    log_receipt_s3(SessionId),
                    {error, {receipt_authority_exhausted, SessionId}}
            end
    end.

%% R3 proof mechanisms (divergence from upstream SQL rowcount-0 stated):
%% epoch fence on the session row — the row's recorded epoch lagging the
%% store's current epoch means a successor moved past this row. Liveness is
%% NOT re-checked here: a callee that exits post-receive surfaces as the
%% {normal,...} unanswered-receipt shape (guard G2 arithmetic: the gate, not
%% liveness, decides when no row exists); the genuinely-dead-session proof
%% is the noproc shape at is_prompt_dead_exit/2 (S4 terminal, never retried).
%% No row at the seam (ets-only sessions) proves nothing: fail closed into
%% the gate/unclassifiable path instead.
-spec proven_lease_loss(binary(), pid()) -> boolean().
proven_lease_loss(SessionId, _Pid) ->
    try
        case ehermes_store:read(sessions, SessionId) of
            {ok, #session{epoch = RowEpoch}} when is_integer(RowEpoch) ->
                case ehermes_store:current_epoch() of
                    CE when is_integer(CE) -> CE > RowEpoch;
                    _ -> false
                end;
            _ -> false
        end
    catch
        _:_ -> false
    end.

%% R8 signature set — byte-exact eHermes strings (upstream originals pinned
%% in spec §2.6 for census reference; upstream signatures stay
%% byte-identical upstream). S1 fires ONLY on an R1-classified receipt
%% timeout with headroom — never for a non-R1 failure (guard G10 narrowness
%% closes the t_90c2cc82 signature-assertion gap).
log_receipt_s1(SessionId) ->
    error_logger:warning_msg(
      "ehr_receipt_timeout: unanswered prompt receipt; will retry session=~s",
      [SessionId]).

log_receipt_s3(SessionId) ->
    error_logger:warning_msg(
      "ehr_receipt_timeout: authority exhausted; terminal session=~s",
      [SessionId]).

log_receipt_s4(SessionId) ->
    error_logger:warning_msg(
      "ehr_receipt_timeout: proven loss (epoch fence or dead session); terminal session=~s",
      [SessionId]).

log_receipt_s5(SessionId) ->
    error_logger:warning_msg(
      "ehr_receipt_timeout: unclassifiable failure at receipt seam; terminal session=~s",
      [SessionId]).

%% The prompt call is the seam's single chokepoint: keep the pre-existing
%% catch E:C shape byte-for-byte (contract continuity) and classify the
%% captured exit above.
prompt_call(Pid, Messages, TryOpts) ->
    try ehr_session_worker:prompt(Pid, Messages, TryOpts) of
        R -> R
    catch
        E:C -> {exit, E, C}
    end.

%% Budget = caller timeout_ms (envelope meta / Opts; spec §4 constants
%% table: authority window per caller, upstream TTL 300 s stays the
%% renewal-row budget — arithmetic shape preserved, absolute value per
%% caller). Default 180000 ms mirrors upstream x1000.
-spec budget_ms(map()) -> pos_integer().
budget_ms(CallOpts) ->
    case maps:get(timeout_ms, CallOpts, undefined) of
        T when is_integer(T), T > 0 -> T;
        _ -> 180000
    end.

elapsed_s(TStartMs) ->
    (erlang:monotonic_time(milli_seconds) - TStartMs) / 1000.0.

call_opts(Envelope) ->
    Base = #{},
    Base1 = case maps:get(model, Envelope, undefined) of
                undefined -> Base;
                M -> Base#{model => M}
            end,
    case maps:get(meta, Envelope, #{}) of
        Meta when is_map(Meta) ->
            case maps:get(timeout_ms, Meta, undefined) of
                undefined -> Base1;
                T when is_integer(T), T > 0 -> Base1#{timeout_ms => T}
            end;
        _ ->
            Base1
    end.

session_id_of(Envelope) ->
    case maps:get(session_id, Envelope, undefined) of
        S when is_binary(S), byte_size(S) > 0 -> S;
        _ -> ehermes_store:new_id()
    end.

resolve_session(ST, Profile, SessionId) ->
    case ets:lookup(ST, SessionId) of
        [{_, Pid}] ->
            case erlang:is_process_alive(Pid) of
                true ->
                    {ok, Pid};
                false ->
                    start_session(ST, Profile, SessionId)
            end;
        [] ->
            start_session(ST, Profile, SessionId)
    end.

start_session(ST, Profile, SessionId) ->
    case ehr_session_sup:start_session([SessionId, Profile]) of
        {ok, Pid} ->
            true = ets:insert(ST, {SessionId, Pid}),
            {ok, Pid};
        {error, R} ->
            {error, R}
    end.

envelope_messages(Envelope) ->
    case maps:get(messages, Envelope, undefined) of
        Ms when is_list(Ms) ->
            Ms;
        _ ->
            case maps:get(prompt, Envelope, undefined) of
                P when is_binary(P) ->
                    [#{<<"role">> => <<"user">>, <<"content">> => P}];
                L when is_list(L) ->
                    L;
                _ ->
                    []
            end
    end.

channel_outcome(CT, Profile, Envelope, Result) ->
    case maps:get(channel, Envelope, undefined) of
        Mod when is_atom(Mod) ->
            case ets:lookup(CT, Mod) of
                [{_, Mod}] ->
                    Content = maps:get(content, Result, <<>>),
                    try Mod:send(Profile, Content) of
                        R -> {sent, R}
                    catch
                        E:C -> {send_failed, E, C}
                    end;
                [] ->
                    not_registered
            end;
        _ ->
            skipped
    end.

-spec check_channel_mod(module()) -> ok | {error, term()}.
check_channel_mod(Mod) ->
    case code:ensure_loaded(Mod) of
        {module, Mod} ->
            Funs = Mod:module_info(exports),
            case lists:member({connect, 1}, Funs)
                 andalso lists:member({handle_in, 2}, Funs)
                 andalso lists:member({send, 2}, Funs) of
                true -> ok;
                false -> {error, {channel_missing_callbacks, Mod}}
            end;
        {error, R} ->
            {error, {channel_unloadable, Mod, R}}
    end.

-spec handle_cast(term(), map()) -> {noreply, map()}.
handle_cast(_Msg, State) ->
    {noreply, State}.

-spec handle_info(term(), map()) -> {noreply, map()}.
handle_info(_Info, State) ->
    {noreply, State}.

-spec terminate(term(), map()) -> ok.
terminate(_Reason, _State) ->
    ok.

-spec code_change(term(), map(), term()) -> {ok, map()}.
code_change(_Vsn, State, _Extra) ->
    {ok, State}.