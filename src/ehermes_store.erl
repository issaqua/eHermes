-module(ehermes_store).

-export([read/2, write/3, write/4, claim/4, claim_write/3, new_id/0,
         current_epoch/0, health/0, health_snapshot/0, digest_sweep/1,
         fence/1, reconcile/1, scan/1]).

-export_type([table/0, key/0, epoch/0, refusal/0]).

-type table() :: atom().
-type key() :: term().
-type epoch() :: non_neg_integer().
-type refusal() :: {replicas_below_N, non_neg_integer(), non_neg_integer()}.

-callback read(table(), key()) -> {ok, term()} | {error, not_found}.
-callback write(table(), key() | undefined, term()) ->
    {ok, epoch()} | {error, refusal()} | {error, epoch_fence}.
-callback write(table(), key() | undefined, term(), epoch()) ->
    {ok, epoch()} | {error, refusal()} | {error, epoch_fence}.
-callback claim(binary(), binary(), term(), term()) ->
    ok | {error, already_claimed}.
-callback claim_write(binary(), table(), {term(), term()}) ->
    ok | {error, claim_conflict}.
-callback new_id() -> binary().
-callback current_epoch() -> epoch().
-callback health() -> map().
-callback health_snapshot() -> map().
-callback digest_sweep(table()) -> {ok, binary()} | {error, term()}.
-callback fence(binary()) -> {ok, epoch()} | {error, term()}.
-callback reconcile(binary()) -> {ok, map()} | {error, term()}.
-callback scan(table()) -> [{key(), term()}].

-spec read(table(), key()) -> {ok, term()} | {error, not_found}.
read(Table, Key) ->
    call({read, Table, Key}).

-spec write(table(), key() | undefined, term()) ->
    {ok, epoch()} | {error, term()}.
write(Table, Key, Value) ->
    call({write, Table, Key, Value, undefined}).

-spec write(table(), key() | undefined, term(), epoch()) ->
    {ok, epoch()} | {error, term()}.
write(Table, Key, Value, Epoch) ->
    call({write, Table, Key, Value, Epoch}).

-spec claim(binary(), binary(), term(), term()) -> ok | {error, term()}.
claim(Scope, Kind, Key, Claimant) ->
    call({claim, Scope, Kind, Key, Claimant}).

-spec claim_write(binary(), table(), {term(), term()}) -> ok | {error, term()}.
claim_write(ClaimId, Table, KeyValue) ->
    call({claim_write, ClaimId, Table, KeyValue}).

-spec new_id() -> binary().
new_id() ->
    ehr_store_ids:new_id().

-spec current_epoch() -> epoch().
current_epoch() ->
    call(current_epoch).

-spec health() -> map().
health() ->
    call(health).

-spec health_snapshot() -> map().
health_snapshot() ->
    call(health_snapshot).

-spec digest_sweep(table()) -> {ok, binary()} | {error, term()}.
digest_sweep(Table) ->
    call({digest_sweep, Table}).

-spec fence(binary()) -> {ok, epoch()} | {error, term()}.
fence(Reason) ->
    call({fence, Reason}).

-spec reconcile(binary()) -> {ok, map()} | {error, term()}.
reconcile(Scope) ->
    call({reconcile, Scope}).

-spec scan(table()) -> [{key(), term()}].
scan(Table) ->
    call({scan, Table}).

-spec call(term()) -> term().
call(Request) ->
    gen_server:call(ehr_store_txn, Request).