-module(ehr_session_worker).
-behaviour(gen_server).

-include("ehermes.hrl").

-export([start_link/2, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         get_session/1, set_status/2]).

-spec start_link(term(), term()) -> {ok, pid()} | ignore | {error, term()}.
start_link(SessionId, Profile) ->
    gen_server:start_link(?MODULE, [SessionId, Profile], []).

-spec init(list()) -> {ok, map()} | {error, term()}.
init([SessionId, Profile]) ->
    Now = os:system_time(milli_seconds),
    S = #session{id = SessionId, profile = Profile, persona = undefined,
                 channel = undefined, status = active, lease_node = node(),
                 epoch = 1, version = 1, created_ms = Now, updated_ms = Now,
                 meta = #{}},
    _ = ehermes_store:write(sessions, SessionId, S),
    {ok, #{id => SessionId, session => S}}.

-spec get_session(pid()) -> {ok, #session{}} | {error, term()}.
get_session(Pid) ->
    gen_server:call(Pid, get_session).

-spec set_status(pid(), atom()) -> ok.
set_status(Pid, Status) ->
    gen_server:call(Pid, {set_status, Status}).

-spec handle_call(term(), term(), map()) -> {reply, term(), map()}.
handle_call(get_session, _From, State) ->
    {reply, {ok, maps:get(session, State)}, State};
handle_call({set_status, Status}, _From, State) ->
    S0 = maps:get(session, State),
    S = S0#session{status = Status,
                   updated_ms = os:system_time(milli_seconds)},
    _ = ehermes_store:write(sessions, S#session.id, S),
    {reply, ok, State#{session := S}};
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_call}, State}.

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