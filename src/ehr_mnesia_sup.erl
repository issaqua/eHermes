-module(ehr_mnesia_sup).
-behaviour(supervisor).

-export([start_link/0, init/1]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    supervisor:start_link({local, ehr_mnesia_sup}, ?MODULE, []).

-spec init(list()) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    {ok, {#{strategy => one_for_one, intensity => 10, period => 60},
          children()}}.

-spec children() -> [supervisor:child_spec()].
children() ->
    [#{id => ehr_store_ids,
       start => {ehr_store_ids, start_link, []},
       restart => permanent,
       shutdown => 5000,
       type => worker,
       modules => [ehr_store_ids]},
     #{id => ehr_store_txn,
       start => {ehr_store_txn, start_link, []},
       restart => permanent,
       shutdown => 5000,
       type => worker,
       modules => [ehr_store_txn]},
     #{id => ehr_mirror_sup,
       start => {ehr_mirror_sup, start_link, []},
       restart => permanent,
       shutdown => 5000,
       type => supervisor,
       modules => [ehr_mirror_sup]},
     #{id => ehr_divergence,
       start => {ehr_divergence, start_link, []},
       restart => permanent,
       shutdown => 5000,
       type => worker,
       modules => [ehr_divergence]}].