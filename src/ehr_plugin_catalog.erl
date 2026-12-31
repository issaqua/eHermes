-module(ehr_plugin_catalog).

-export([validate/0, catalog/0, lookup/1]).

-spec catalog() -> [term()].
catalog() ->
    application:get_env(ehermes, plugins, []).

-spec lookup(module()) -> {ok, term()} | error.
lookup(Mod) ->
    case lists:dropwhile(fun(E) -> plugin_module(E) =/= Mod end, catalog()) of
        [E | _] -> {ok, E};
        [] -> error
    end.

-spec plugin_module(term()) -> module() | undefined.
plugin_module(Mod) when is_atom(Mod) -> Mod;
plugin_module({Mod, _Sha}) when is_atom(Mod) -> Mod;
plugin_module(_) -> undefined.

-spec validate() -> ok | {error, term()}.
validate() ->
    lists:foldl(fun(E, Acc) ->
        case Acc of
            {error, _} -> Acc;
            ok -> validate_entry(E)
        end
    end, ok, catalog()).

-spec validate_entry(term()) -> ok | {error, term()}.
validate_entry(Mod) when is_atom(Mod) ->
    validate_module(Mod);
validate_entry({Mod, Sha}) when is_atom(Mod), is_binary(Sha) ->
    case validate_module(Mod) of
        ok -> ok;
        {error, _} = E -> E
    end;
validate_entry(Other) ->
    {error, {bad_plugin_entry, Other}}.

-spec validate_module(module()) -> ok | {error, term()}.
validate_module(Mod) ->
    case code:ensure_loaded(Mod) of
        {module, Mod} ->
            case exports_plugin_callbacks(Mod) of
                true -> ok;
                false -> {error, {plugin_missing_callbacks, Mod}}
            end;
        {error, R} ->
            {error, {plugin_unloadable, Mod, R}}
    end.

-spec exports_plugin_callbacks(module()) -> boolean().
exports_plugin_callbacks(Mod) ->
    Funs = Mod:module_info(exports),
    lists:member({register, 1}, Funs) andalso lists:member({schema, 0}, Funs).