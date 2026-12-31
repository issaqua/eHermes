-module(ehr_tool).
-behaviour(gen_server).

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         register_tool/1, dispatch/2, list_tools/0]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ehr_tool}, ?MODULE, [], []).

-spec init(list()) -> {ok, atom()}.
init([]) ->
    {ok, ets:new(ehr_tool_registry, [named_table, set, public])}.

-spec register_tool(module()) -> ok | {error, term()}.
register_tool(Mod) when is_atom(Mod) ->
    gen_server:call(ehr_tool, {register, Mod});
register_tool(_) ->
    {error, bad_module}.

-spec dispatch(module(), term()) -> {ok, term()} | {error, term()}.
dispatch(Name, Args) when is_atom(Name) ->
    gen_server:call(ehr_tool, {dispatch, Name, Args});
dispatch(_, _) ->
    {error, bad_tool}.

-spec list_tools() -> [module()].
list_tools() ->
    [M || {M, _} <- ets:tab2list(ehr_tool_registry)].

-spec handle_call(term(), term(), atom()) -> {reply, term(), atom()}.
handle_call({register, Mod}, _From, Tab) ->
    case check_tool_mod(Mod) of
        ok ->
            true = ets:insert(Tab, {Mod, Mod}),
            {reply, ok, Tab};
        {error, R} ->
            {reply, {error, R}, Tab}
    end;
handle_call({dispatch, Name, Args}, _From, Tab) ->
    case ets:lookup(Tab, Name) of
        [{_, Mod}] ->
            {reply, safe_execute(Mod, Args), Tab};
        [] ->
            {reply, {error, unknown_tool}, Tab}
    end;
handle_call(list, _From, Tab) ->
    {reply, [M || {M, _} <- ets:tab2list(Tab)], Tab};
handle_call(_Request, _From, Tab) ->
    {reply, {error, unknown_call}, Tab}.

-spec check_tool_mod(module()) -> ok | {error, term()}.
check_tool_mod(Mod) ->
    case code:ensure_loaded(Mod) of
        {module, Mod} ->
            Funs = Mod:module_info(exports),
            case lists:member({schema, 0}, Funs)
                 andalso lists:member({execute, 2}, Funs)
                 andalso lists:member({check, 0}, Funs) of
                true -> ok;
                false -> {error, {tool_missing_callbacks, Mod}}
            end;
        {error, R} ->
            {error, {tool_unloadable, Mod, R}}
    end.

-spec safe_execute(module(), term()) -> {ok, term()} | {error, term()}.
safe_execute(Mod, Args) ->
    try {ok, Mod:execute(Args, #{})} of
        R -> R
    catch
        E:C -> {error, {E, C}}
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