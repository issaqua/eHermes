-module(ehr_cron).
-behaviour(gen_server).

-include("ehermes.hrl").

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         add_job/3, list_jobs/0]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ehr_cron}, ?MODULE, [], []).

-spec init(list()) -> {ok, term()}.
init([]) ->
    {ok, tick(tick_interval())}.

-spec tick_interval() -> pos_integer().
tick_interval() ->
    case application:get_env(ehermes, cron_tick_ms, 1000) of
        I when is_integer(I), I > 0 -> I;
        _ -> 1000
    end.

-spec tick(pos_integer()) -> reference().
tick(Interval) ->
    erlang:start_timer(Interval, self(), cron_tick).

-spec add_job(binary(), module(), pos_integer()) ->
    {ok, binary()} | {error, term()}.
add_job(Name, Mod, PeriodMs) when is_atom(Mod), PeriodMs > 0 ->
    Id = ehermes_store:new_id(),
    Now = os:system_time(milli_seconds),
    J = #job{id = Id, name = Name, profile = <<"default">>,
             schedule = PeriodMs, enabled = true, behaviour_mod = Mod,
             last_fire_ms = 0, next_fire_ms = Now + PeriodMs,
             catchup = false, epoch = 1, version = 1, updated_ms = Now},
    case ehermes_store:write(jobs, Id, J) of
        {ok, _} -> {ok, Id};
        {error, R} -> {error, R}
    end;
add_job(_, _, _) ->
    {error, bad_job}.

-spec list_jobs() -> [#job{}].
list_jobs() ->
    [J || {_K, J} <- ehermes_store:scan(jobs), element(1, J) =:= job].

-spec handle_call(term(), term(), term()) -> {reply, term(), term()}.
handle_call(list_jobs, _From, State) ->
    {reply, list_jobs(), State};
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_call}, State}.

-spec handle_cast(term(), term()) -> {noreply, term()}.
handle_cast(_Msg, State) ->
    {noreply, State}.

-spec handle_info(term(), term()) -> {noreply, term()}.
handle_info({timeout, _Ref, cron_tick}, _State) ->
    tick_jobs(),
    {noreply, tick(tick_interval())};
handle_info(_Info, State) ->
    {noreply, State}.

-spec terminate(term(), term()) -> ok.
terminate(_Reason, _State) ->
    ok.

-spec code_change(term(), term(), term()) -> {ok, term()}.
code_change(_Vsn, State, _Extra) ->
    {ok, State}.

-spec tick_jobs() -> ok.
tick_jobs() ->
    Now = os:system_time(milli_seconds),
    Due = [J || J <- list_jobs(),
                J#job.enabled =:= true,
                J#job.next_fire_ms =< Now],
    lists:foreach(fun(J) -> fire(J, Now) end, Due),
    ok.

-spec fire(#job{}, integer()) -> ok.
fire(J, Now) ->
    Mod = J#job.behaviour_mod,
    Spec = #{name => J#job.name, profile => J#job.profile,
             schedule => J#job.schedule},
    try apply(Mod, run, [Spec]) of
        _ -> ok
    catch
        E:C ->
            error_logger:warning_msg("job ~p failed: ~p:~p",
                                     [J#job.name, E, C])
    end,
    Period = J#job.schedule,
    J1 = J#job{last_fire_ms = Now, next_fire_ms = Now + Period,
               version = J#job.version + 1, updated_ms = Now},
    _ = ehermes_store:write(jobs, J1#job.id, J1),
    ok.