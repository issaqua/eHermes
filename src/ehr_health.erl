-module(ehr_health).
-behaviour(gen_server).

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         ready/0, probe/0]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ehr_health}, ?MODULE, [], []).

-spec init(list()) -> {ok, map()}.
init([]) ->
    {ok, #{}}.

-spec probe() -> map().
probe() ->
    ehermes_store:health().

-spec ready() -> boolean().
ready() ->
    H = probe(),
    maps:get(schema_running, H, no) =:= yes.

-spec handle_call(term(), term(), map()) -> {reply, term(), map()}.
handle_call(probe, _From, State) ->
    {reply, probe(), State};
handle_call(ready, _From, State) ->
    {reply, ready(), State};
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