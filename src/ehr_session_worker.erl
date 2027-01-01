-module(ehr_session_worker).
-behaviour(gen_server).

-include("ehermes.hrl").

-define(DEFAULT_SYSTEM_PROMPT,
        <<"You are eHermes, the estate agent platform (Erlang/OTP).">>).

-export([start_link/2, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         get_session/1, set_status/2, prompt/2, prompt/3]).

-spec start_link(term(), term()) -> {ok, pid()} | ignore | {error, term()}.
start_link(SessionId, Profile) ->
    gen_server:start_link(?MODULE, [SessionId, Profile], []).

-spec init(list()) -> {ok, map()} | {error, term()}.
init([SessionId, Profile]) ->
    Now = os:system_time(milli_seconds),
    %% Receipt-fold correctness (kanban t_851fee46): the initial row must be
    %% stamped with the CURRENT store epoch, not a hardcoded 1 — a stale row
    %% epoch after any fence bump makes the receipt seam's proven-loss fence
    %% comparison (CE > RowEpoch) fire spuriously on fresh sessions. The
    %% same helper already stamps every later write (prompt telemetry path).
    S = #session{id = SessionId, profile = Profile, persona = undefined,
                 channel = undefined, status = active, lease_node = node(),
                 epoch = current_epoch_safe(), version = 1,
                 created_ms = Now, updated_ms = Now,
                 meta = #{}},
    _ = ehermes_store:write(sessions, SessionId, S),
    {ok, #{id => SessionId, session => S, messages => [], seq => 0}}.

-spec get_session(pid()) -> {ok, #session{}} | {error, term()}.
get_session(Pid) ->
    gen_server:call(Pid, get_session).

-spec set_status(pid(), atom()) -> ok.
set_status(Pid, Status) ->
    gen_server:call(Pid, {set_status, Status}).

%% Agent-core turn (ADR-0003 row A: preflight -> api_call -> tool_round ->
%% final_response). Messages are wire-shaped maps (binary keys). Opts:
%% model (registry id), timeout_ms, max_tool_rounds. Store rows (messages,
%% telemetry) are best-effort: below the replica floor the fail-closed write
%% refusal is not an execution failure (protocol S7: durability = Git mirror).
%% The final-response content passes the response-contract compliance layer
%% (ehr_response_contract; AB-DIAGNOSIS-EHAB-2026-12-31-r1-r1 section 7):
%% bare-answer / array-only prompt classes carry the bare extraction value;
%% ambiguous content passes through unchanged and the strict graders decide.
%% The applied class is recorded in telemetry counters - never silent.
-spec prompt(pid(), [map()]) -> {ok, map()} | {error, term()}.
prompt(Pid, Messages) ->
    prompt(Pid, Messages, #{}).

-spec prompt(pid(), [map()], map()) -> {ok, map()} | {error, term()}.
prompt(Pid, Messages, Opts) when is_pid(Pid), is_list(Messages),
                                 is_map(Opts) ->
    gen_server:call(Pid, {prompt, Messages, Opts}, call_timeout(Opts)).

call_timeout(Opts) ->
    maps:get(timeout_ms, Opts, 180000).

-spec handle_call(term(), term(), map()) -> {reply, term(), map()}.
handle_call(get_session, _From, State) ->
    {reply, {ok, maps:get(session, State)}, State};
handle_call({set_status, Status}, _From, State) ->
    S0 = maps:get(session, State),
    S = S0#session{status = Status,
                   updated_ms = os:system_time(milli_seconds)},
    _ = ehermes_store:write(sessions, S#session.id, S),
    {reply, ok, State#{session := S}};
handle_call({prompt, Messages, Opts}, _From, State) ->
    S = maps:get(session, State),
    Model = maps:get(model, Opts, default_model()),
    UserMsgs = [wire_msg(M) || M <- Messages, is_map(M)],
    Hist = maps:get(messages, State, []),
    Wire0 = [system_prompt() | Hist ++ UserMsgs],
    MaxRounds = pos_int(maps:get(max_tool_rounds, Opts, 4)),
    Seq0 = maps:get(seq, State, 0),
    case run_rounds(Wire0, Model, MaxRounds, 0) of
        {ok, R, Rounds, WireFinal} ->
            RawContent = bin(maps:get(content, R, <<>>)),
            {Content, ContractClass, ContractApplied} =
                ehr_response_contract:comply(RawContent, UserMsgs),
            TCs = tool_calls_of(R),
            Usage = maps:get(usage, R, #{}),
            Seq1 = persist_turn(S#session.id, Seq0, UserMsgs, Content, TCs,
                                Usage),
            MetricsBase = metrics_of(R, Model),
            Metrics = MetricsBase#{
                response_contract_class => ContractClass,
                response_contract_applied => ContractApplied},
            _ = ehermes_store:write(telemetry, ehermes_store:new_id(),
                                    telemetry_row(S#session.id, Metrics)),
            State2 = State#{messages => WireFinal, seq => Seq1},
            {reply, {ok, #{content => Content, metrics => Metrics,
                           tool_rounds => Rounds}}, State2};
        {error, R2} ->
            {reply, {error, R2}, State}
    end;
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_call}, State}.

run_rounds(Wire, Model, Max, Round) ->
    case ehr_model:chat(Model, Wire) of
        {ok, R} ->
            TCs = tool_calls_of(R),
            Asst = wire_msg(#{<<"role">> => <<"assistant">>,
                              <<"content">> => bin(maps:get(content, R, <<>>)),
                              <<"tool_calls">> => TCs}),
            Wire2 = Wire ++ [Asst],
            case TCs of
                [] ->
                    {ok, R, Round, Wire2};
                _ when Round < Max ->
                    ToolMsgs = [tool_result_msg(TC) || TC <- TCs],
                    run_rounds(Wire2 ++ ToolMsgs, Model, Max, Round + 1);
                _ ->
                    {ok, R, Round, Wire2}
            end;
        {error, R} ->
            {error, R}
    end.

tool_calls_of(R) ->
    case maps:get(tool_calls, R, []) of
        TCs when is_list(TCs) -> TCs;
        _ -> []
    end.

tool_result_msg(TC) when is_map(TC) ->
    Name = bin(maps:get(<<"name">>, TC, <<>>)),
    ArgsBin = bin(maps:get(<<"arguments">>, TC, <<>>)),
    Args = decode_args(ArgsBin),
    Result = case find_tool_module(Name) of
                 {ok, Mod} ->
                     case ehr_tool:dispatch(Mod, Args) of
                         {ok, Term} -> ehr_json:encode_canonical(#{ok => Term});
                         {error, E} -> ehr_json:encode_canonical(#{error => E})
                     end;
                 error ->
                     ehr_json:encode_canonical(#{error => <<"unknown_tool">>,
                                                 tool => Name})
             end,
    #{<<"role">> => <<"tool">>,
      <<"tool_call_id">> => bin(maps:get(<<"id">>, TC, null)),
      <<"content">> => Result}.

-spec find_tool_module(binary()) -> {ok, module()} | error.
find_tool_module(Name) ->
    case [M || M <- ehr_tool:list_tools(),
               atom_to_binary(M, utf8) =:= Name] of
        [M | _] -> {ok, M};
        [] -> error
    end.

decode_args(Bin) when is_binary(Bin) ->
    case ehr_json:decode(Bin) of
        {ok, Term} -> Term;
        {error, _} -> Bin
    end.

metrics_of(R, Model) ->
    U = maps:get(usage, R, #{}),
    Raw = maps:get(<<"prompt_tokens">>, U, undefined),
    Reused = cached_tokens(U),
    Comp = maps:get(<<"completion_tokens">>, U, undefined),
    Prefill = case Raw of
                  R0 when is_integer(R0), is_integer(Reused) -> R0 - Reused;
                  _ -> undefined
              end,
    TtftMs = maps:get(ttft_ms, R, undefined),
    WallMs = maps:get(wall_ms, R, undefined),
    #{prompt_tokens_raw => Raw,
      prompt_tokens_prefill => Prefill,
      prompt_tokens_cache_reused => Reused,
      completion_tokens => Comp,
      ttft_s => secs(TtftMs),
      wall_s => secs(WallMs),
      ttft_ms => TtftMs,
      wall_ms => WallMs,
      streamed => maps:get(streamed, R, undefined),
      usage_reported => map_size(U) > 0,
      model_pin => Model,
      engine_slot => engine_slot(),
      finish_reason => maps:get(finish_reason, R, undefined)}.

cached_tokens(U) ->
    case maps:get(<<"prompt_tokens_details">>, U, undefined) of
        D when is_map(D) ->
            maps:get(<<"cached_tokens">>, D, 0);
        _ ->
            0
    end.

secs(undefined) -> undefined;
secs(Ms) when is_integer(Ms) -> Ms / 1000.0.

pos_int(I) when is_integer(I), I > 0 -> I;
pos_int(_) -> 4.

engine_slot() ->
    application:get_env(ehermes, engine_slot, <<"unset">>).

default_model() ->
    application:get_env(ehermes, default_model, undefined).

system_prompt() ->
    #{<<"role">> => <<"system">>,
      <<"content">> => application:get_env(ehermes, system_prompt,
                                           ?DEFAULT_SYSTEM_PROMPT)}.

wire_msg(M) ->
    Base = #{<<"role">> => bin(maps:get(<<"role">>, M, maps:get(role, M, undefined))),
             <<"content">> => content_bin(maps:get(<<"content">>, M,
                                                   maps:get(content, M, undefined)))},
    case tool_calls_val(M) of
        TCs when is_list(TCs) -> Base#{<<"tool_calls">> => TCs};
        _ -> Base
    end.

tool_calls_val(M) ->
    case maps:get(<<"tool_calls">>, M, undefined) of
        undefined -> maps:get(tool_calls, M, undefined);
        V -> V
    end.

content_bin(undefined) -> <<>>;
content_bin(B) when is_binary(B) -> B;
content_bin(L) when is_list(L) -> list_to_binary(L);
content_bin(A) when is_atom(A) -> atom_to_binary(A, utf8).

bin(undefined) -> <<>>;
bin(B) when is_binary(B) -> B;
bin(L) when is_list(L) -> list_to_binary(L);
bin(A) when is_atom(A) -> atom_to_binary(A, utf8).

persist_turn(SessionId, Seq0, UserMsgs, Content, TCs, Usage) ->
    Seq1 = lists:foldl(fun(_M, Acc) ->
        persist_message(SessionId, Acc, <<"user">>, <<>>, [], #{}),
        Acc + 1
    end, Seq0, UserMsgs),
    persist_message(SessionId, Seq1, <<"assistant">>, Content, TCs, Usage),
    Seq1 + 1.

persist_message(SessionId, Seq, Role, Content, ToolCalls, Usage) ->
    Row = #message{session_id = SessionId, seq = Seq,
                   id = ehermes_store:new_id(), role = Role,
                   lane = <<"main">>, content = Content,
                   tool_calls = ToolCalls, usage = Usage,
                   epoch = current_epoch_safe(),
                   created_ms = os:system_time(milli_seconds)},
    _ = ehermes_store:write(messages, Row#message.id, Row),
    ok.

current_epoch_safe() ->
    try ehermes_store:current_epoch() of
        E when is_integer(E) -> E
    catch
        E:C ->
            _ = {E, C},
            1
    end.

telemetry_row(SessionId, Metrics) ->
    #telemetry{id = ehermes_store:new_id(), kind = prompt_exec,
               session_id = SessionId, node = node(),
               epoch = current_epoch_safe(), counters = Metrics,
               ts_ms = os:system_time(milli_seconds)}.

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