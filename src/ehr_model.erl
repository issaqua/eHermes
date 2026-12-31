-module(ehr_model).
-behaviour(gen_server).
-behaviour(ehermes_model).

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         register_model/1, list_models/0, chat/2, model_config/1]).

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

%% Prompt-execution entry (ADR-0003 row F): dispatch to the configured
%% provider adapter. Unconfigured models stay fail-closed not_configured
%% (parity-map model row); config resolution order: app env override
%% {model_config, Id} (runner control, no store dependency), then the
%% kv_config row <<"model/", Id>>.
-spec chat(ehermes_model:model_id(), [ehermes_model:chat_message()]) ->
    ehermes_model:completion().
chat(Model, Messages) when is_binary(Model), is_list(Messages) ->
    case model_config(Model) of
        {ok, Cfg} ->
            Url = maps:get(url, Cfg),
            WireModel = bin(maps:get(model, Cfg, Model)),
            Opts = adapter_opts(Cfg),
            try ehr_provider_http:chat(Url, WireModel, Messages, Opts) of
                {ok, R} -> {ok, R};
                {error, R} -> {error, R}
            catch
                E:C -> {error, {provider_exception, E, C}}
            end;
        {error, R} -> {error, R};
        not_configured -> {error, not_configured}
    end;
chat(Model, _) ->
    {error, {bad_model_id, Model}}.

-spec model_config(ehermes_model:model_id()) ->
    {ok, map()} | {error, term()} | not_configured.
model_config(Model) when is_binary(Model) ->
    case application:get_env(ehermes, model_configs) of
        {ok, M} when is_map(M) ->
            case maps:get(Model, M, undefined) of
                Cfg when is_map(Cfg) -> validate_cfg(Cfg);
                undefined -> kv_model_config(Model)
            end;
        _ ->
            kv_model_config(Model)
    end;
model_config(_) ->
    not_configured.

kv_model_config(Model) ->
    Path = <<"model/", Model/binary>>,
    try ehermes_store:read(kv_config, Path) of
        {ok, Row} when tuple_size(Row) >= 2, element(1, Row) =:= kv ->
            validate_cfg(element(2, Row));
        {error, not_found} ->
            not_configured;
        _ ->
            not_configured
    catch
        E:C -> {error, {config_unreadable, E, C}}
    end.

validate_cfg(Cfg) ->
    case maps:get(url, Cfg, undefined) of
        U when is_binary(U), byte_size(U) > 0 -> {ok, Cfg};
        _ -> {error, {bad_model_config, no_url}}
    end.

adapter_opts(Cfg) ->
    Key = case maps:get(key_env, Cfg, undefined) of
              K when is_binary(K), byte_size(K) > 0 ->
                  case os:getenv(binary_to_list(K)) of
                      false -> undefined;
                      V -> list_to_binary(V)
                  end;
              _ ->
                  undefined
          end,
    #{key => Key,
      stream => maps:get(stream, Cfg, true),
      max_tokens => maps:get(max_tokens, Cfg, 1024),
      timeout_ms => maps:get(timeout_ms, Cfg, 60000)}.

bin(undefined) -> <<>>;
bin(B) when is_binary(B) -> B;
bin(L) when is_list(L) -> list_to_binary(L);
bin(A) when is_atom(A) -> atom_to_binary(A, utf8).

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