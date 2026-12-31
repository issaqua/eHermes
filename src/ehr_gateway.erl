-module(ehr_gateway).
-behaviour(gen_server).

-include("ehermes.hrl").

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         set_status/1, get_status/1, connect/1, list_channels/0]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ehr_gateway}, ?MODULE, [], []).

-spec init(list()) -> {ok, atom()}.
init([]) ->
    {ok, ets:new(ehr_channel_registry, [named_table, set, public])}.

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

-spec handle_call(term(), term(), atom()) -> {reply, term(), atom()}.
handle_call({connect, Mod}, _From, Tab) ->
    case check_channel_mod(Mod) of
        ok ->
            true = ets:insert(Tab, {Mod, Mod}),
            {reply, ok, Tab};
        {error, R} ->
            {reply, {error, R}, Tab}
    end;
handle_call(list, _From, Tab) ->
    {reply, [M || {M, _} <- ets:tab2list(Tab)], Tab};
handle_call(_Request, _From, Tab) ->
    {reply, {error, unknown_call}, Tab}.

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