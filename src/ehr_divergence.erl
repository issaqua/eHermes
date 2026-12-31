-module(ehr_divergence).
-behaviour(gen_server).

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ehr_divergence}, ?MODULE, [], []).

-spec init(list()) -> {ok, term()}.
init([]) ->
    {ok, tick(poll_interval())}.

-spec poll_interval() -> pos_integer().
poll_interval() ->
    case application:get_env(ehermes, divergence_poll_ms, 5000) of
        I when is_integer(I) -> I;
        _ -> 5000
    end.

-spec tick(pos_integer()) -> reference().
tick(Interval) ->
    erlang:start_timer(Interval, self(), divergence_tick).

-spec handle_call(term(), term(), term()) -> {reply, term(), term()}.
handle_call(_Request, _From, State) ->
    {reply, ok, State}.

-spec handle_cast(term(), term()) -> {noreply, term()}.
handle_cast(_Msg, State) ->
    {noreply, State}.

-spec handle_info(term(), term()) -> {noreply, term()}.
handle_info({timeout, _Ref, divergence_tick}, _State) ->
    refresh(),
    {noreply, tick(poll_interval())};
handle_info(_Info, State) ->
    {noreply, State}.

-spec terminate(term(), term()) -> ok.
terminate(_Reason, _State) ->
    ok.

-spec code_change(term(), term(), term()) -> {ok, term()}.
code_change(_Vsn, State, _Extra) ->
    {ok, State}.

-spec refresh() -> ok.
refresh() ->
    try
        case ets:info(ehr_health_cache, name) of
            undefined ->
                ok;
            _ ->
                ets:insert(ehr_health_cache,
                           {snapshot, ehermes_store:health_snapshot()})
        end
    catch
        E:R ->
            error_logger:warning_msg("divergence refresh failed: ~p:~p",
                                     [E, R])
    end,
    ok.