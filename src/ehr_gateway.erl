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

do_ingest(Profile, Envelope, State) ->
    #{session_tab := ST, channel_tab := CT} = State,
    SessionId = session_id_of(Envelope),
    case resolve_session(ST, Profile, SessionId) of
        {ok, Pid} ->
            Messages = envelope_messages(Envelope),
            CallOpts = call_opts(Envelope),
            try ehr_session_worker:prompt(Pid, Messages, CallOpts) of
                {ok, Result} ->
                    _ = set_status(Profile),
                    ChannelOutcome = channel_outcome(CT, Profile, Envelope,
                                                     Result),
                    Ingress = #{profile => Profile, session_id => SessionId,
                                channel_outcome => ChannelOutcome},
                    {reply, {ok, Result#{ingress => Ingress}}, State};
                {error, R} ->
                    {reply, {error, R}, State}
            catch
                E:C ->
                    {reply, {error, {session_call_failed, E, C}}, State}
            end;
        {error, R} ->
            {reply, {error, {session_start_failed, R}}, State}
    end.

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