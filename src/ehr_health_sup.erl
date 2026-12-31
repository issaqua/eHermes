-module(ehr_health_sup).
-behaviour(supervisor).

-export([start_link/0, init/1]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    supervisor:start_link({local, ehr_health_sup}, ?MODULE, []).

-spec init(list()) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    {ok, {#{strategy => one_for_one, intensity => 10, period => 60},
          [#{id => ehr_health,
             start => {ehr_health, start_link, []},
             restart => permanent, shutdown => 5000, type => worker,
             modules => [ehr_health]}]}}.