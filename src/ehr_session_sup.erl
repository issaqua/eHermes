-module(ehr_session_sup).
-behaviour(supervisor).

-export([start_link/0, init/1, start_session/1]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    supervisor:start_link({local, ehr_session_sup}, ?MODULE, []).

-spec init(list()) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    {ok, {#{strategy => simple_one_for_one, intensity => 10, period => 60},
          [#{id => ehr_session_worker,
             start => {ehr_session_worker, start_link, []},
             restart => temporary, shutdown => 5000, type => worker,
             modules => [ehr_session_worker]}]}}.

-spec start_session(list()) -> {ok, pid()} | {error, term()}.
start_session(Args) ->
    supervisor:start_child(ehr_session_sup, Args).