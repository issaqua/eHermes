-module(ehr_root_sup).
-behaviour(supervisor).

-export([start_link/0, init/1]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    supervisor:start_link({local, ehr_root_sup}, ?MODULE, []).

-spec init(list()) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    {ok, {strategy(one_for_one), children()}}.

-spec strategy(one_for_one) -> supervisor:sup_flags().
strategy(one_for_one) ->
    #{strategy => one_for_one, intensity => 10, period => 60}.

-spec children() -> [supervisor:child_spec()].
children() ->
    [subtree(ehr_mnesia_sup),
     subtree(ehr_config_sup),
     subtree(ehr_model_sup),
     subtree(ehr_session_sup),
     subtree(ehr_tool_sup),
     subtree(ehr_gateway_sup),
     subtree(ehr_cron_sup),
     subtree(ehr_kanban_sup),
     subtree(ehr_skills_sup),
     subtree(ehr_health_sup)].

-spec subtree(module()) -> supervisor:child_spec().
subtree(Mod) ->
    #{id => Mod,
      start => {Mod, start_link, []},
      restart => permanent,
      shutdown => 5000,
      type => supervisor,
      modules => [Mod]}.