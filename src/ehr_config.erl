-module(ehr_config).
-behaviour(gen_server).

-include("ehermes.hrl").

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         get_config/1, put_config/2, list_config/0]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ehr_config}, ?MODULE, [], []).

-spec init(list()) -> {ok, map()}.
init([]) ->
    {ok, #{}}.

-spec get_config(binary()) -> {ok, term()} | {error, not_found}.
get_config(Path) ->
    ehermes_store:read(kv_config, Path).

-spec put_config(binary(), term()) -> {ok, non_neg_integer()} | {error, term()}.
put_config(Path, Value) ->
    Now = os:system_time(milli_seconds),
    Row = #kv{path = Path, value = Value, updated_ms = Now,
              updated_by = node()},
    ehermes_store:write(kv_config, Path, Row).

-spec list_config() -> [{binary(), #kv{}}].
list_config() ->
    [{K, V} || {K, V} <- ehermes_store:scan(kv_config),
               element(1, V) =:= kv].

-spec handle_call(term(), term(), map()) -> {reply, term(), map()}.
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