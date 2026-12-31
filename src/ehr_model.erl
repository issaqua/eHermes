-module(ehr_model).
-behaviour(gen_server).
-behaviour(ehermes_model).

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         register_model/1, list_models/0, chat/2]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ehr_model}, ?MODULE, [], []).

-spec init(list()) -> {ok, atom()}.
init([]) ->
    {ok, ets:new(ehr_model_registry, [named_table, set, public])}.

-spec register_model(binary()) -> ok.
register_model(Id) ->
    gen_server:call(ehr_model, {register, Id}).

-spec list_models() -> [binary()].
list_models() ->
    [Id || {Id, _} <- ets:tab2list(ehr_model_registry)].

-spec chat(ehermes_model:model_id(), [ehermes_model:chat_message()]) ->
    ehermes_model:completion().
chat(_Model, _Messages) ->
    {error, not_configured}.

-spec handle_call(term(), term(), atom()) -> {reply, term(), atom()}.
handle_call({register, Id}, _From, Tab) ->
    true = ets:insert(Tab, {Id, node()}),
    {reply, ok, Tab};
handle_call(list, _From, Tab) ->
    {reply, [Id || {Id, _} <- ets:tab2list(Tab)], Tab};
handle_call(_Request, _From, Tab) ->
    {reply, {error, unknown_call}, Tab}.

-spec handle_cast(term(), atom()) -> {noreply, atom()}.
handle_cast(_Msg, Tab) ->
    {noreply, Tab}.

-spec handle_info(term(), atom()) -> {noreply, atom()}.
handle_info(_Info, Tab) ->
    {noreply, Tab}.

-spec terminate(term(), atom()) -> ok.
terminate(_Reason, _Tab) ->
    ok.

-spec code_change(term(), atom(), term()) -> {ok, atom()}.
code_change(_Vsn, Tab, _Extra) ->
    {ok, Tab}.