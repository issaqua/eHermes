-module(ehermes_app).
-behaviour(application).

-export([start/2, stop/1]).

-spec start(atom(), term()) -> {ok, pid()} | {error, term()}.
start(_StartType, _StartArgs) ->
    case ehr_plugin_catalog:validate() of
        ok ->
            ehr_root_sup:start_link();
        {error, Reason} ->
            {error, {boot_refusal, Reason}}
    end.

-spec stop(term()) -> ok.
stop(_State) ->
    ok.