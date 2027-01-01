-module(ehr_store_txn).
-behaviour(gen_server).

-include("ehermes.hrl").

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3]).

-define(SERVER, ?MODULE).
-define(CACHE_TAB, ehr_health_cache).
-define(EPOCH_KEY, epoch).
-define(MIRROR_SCOPE, <<"default">>).
-define(MIRROR_FILE, "journal.jsonl").

-define(DATA_TABLES,
        [sessions, messages, jobs, kanban_boards, kanban_cards,
         kv_config, telemetry, checkpoints, memory, skill_usage,
         gateway_status, kanban_runs, kanban_events]).

-define(ALL_TABLES,
        [sessions, messages, jobs, kanban_boards, kanban_cards,
         claims, kv_config, epoch_state, write_journal, mirror_state,
         telemetry, checkpoints, memory, skill_usage, gateway_status,
         kanban_runs, kanban_events]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ?SERVER}, ?MODULE, [], []).

-spec init(list()) -> {ok, map()} | {stop, term()}.
init([]) ->
    Floor = app_env(replica_floor, 2),
    Dir = normalize_str(app_env(mnesia_dir, "mnesia")),
    Nodes = app_env(nodes, [node()]),
    ok = application:set_env(mnesia, dir, Dir),
    case ensure_schema(Dir) of
        ok ->
            case mnesia:start() of
                ok ->
                    case ensure_tables(Nodes) of
                        ok ->
                            case ensure_epoch_row(Floor, Nodes) of
                                {ok, Epoch} ->
                                    Cache = cache_tab(),
                                    State = #{epoch => Epoch, floor_n => Floor,
                                              nodes => Nodes, dir => Dir,
                                              cache => Cache, refusals => 0},
                                    ets:insert(Cache,
                                               {snapshot, snapshot_map(State)}),
                                    {ok, State};
                                {error, R} ->
                                    {stop, {epoch_init_failed, R}}
                            end;
                        {error, R} ->
                            {stop, {table_init_failed, R}}
                    end;
                {error, R} ->
                    {stop, {mnesia_start_failed, R}}
            end;
        {error, R} ->
            {stop, {schema_init_failed, R}}
    end.

-spec app_env(atom(), term()) -> term().
app_env(Key, Default) ->
    application:get_env(ehermes, Key, Default).

-spec normalize_str(term()) -> string().
normalize_str(B) when is_binary(B) -> binary_to_list(B);
normalize_str(S) when is_list(S) -> S;
normalize_str(A) when is_atom(A) -> atom_to_list(A).

-spec cache_tab() -> atom().
cache_tab() ->
    case ets:info(?CACHE_TAB, name) of
        undefined -> ets:new(?CACHE_TAB, [named_table, public, set]);
        Name -> Name
    end.

-spec ensure_schema(string()) -> ok | {error, term()}.
ensure_schema(Dir) ->
    SchemaFile = filename:join(Dir, "schema.DAT"),
    case filelib:is_file(SchemaFile) of
        true ->
            ok;
        false ->
            ok = filelib:ensure_dir(filename:join(Dir, "x")),
            case mnesia:create_schema([node()]) of
                ok -> ok;
                {error, {_, {already_exists, _}}} -> ok;
                {error, R} -> {error, R}
            end
    end.

-spec ensure_tables([node()]) -> ok | {error, term()}.
ensure_tables(Nodes) ->
    try
        lists:foreach(fun(T) -> create_table_if_absent(T, Nodes) end,
                      ?ALL_TABLES),
        ok
    catch
        E:R -> {error, {E, R}}
    end.

-spec create_table_if_absent(atom(), [node()]) -> ok.
create_table_if_absent(Table, Nodes) ->
    Opts = [{disc_copies, Nodes}],
    case mnesia:create_table(Table, Opts) of
        {atomic, ok} -> ok;
        {aborted, {already_exists, Table}} -> ok;
        {aborted, {already_exists, Table, _}} -> ok;
        {aborted, R} -> erlang:error({create_table_failed, Table, R})
    end.

-spec ensure_epoch_row(pos_integer(), [node()]) ->
    {ok, non_neg_integer()} | {error, term()}.
ensure_epoch_row(Floor, Nodes) ->
    Res = mnesia:transaction(fun() ->
        case mnesia:read({epoch_state, ?EPOCH_KEY}) of
            [] ->
                Row = #epoch_state{key = ?EPOCH_KEY, current_epoch = 1,
                                   floor_n = Floor, configured = Nodes,
                                   last_fence_ms = 0,
                                   last_fence_reason = <<>>, degraded = false},
                JR = journal_rec(kv_config, ?EPOCH_KEY, Row, 1),
                ok = mnesia:write({epoch_state, ?EPOCH_KEY, Row}),
                ok = mnesia:write({write_journal, JR#journal.id, JR}),
                {ok, 1};
            [Row] ->
                E = row_value(Row),
                {ok, E#epoch_state.current_epoch};
            _ ->
                {error, epoch_row_corrupt}
        end
    end),
    case Res of
        {atomic, {ok, CE}} -> {ok, CE};
        {aborted, R} -> {error, R}
    end.

-spec journal_rec(atom(), term(), term(), non_neg_integer()) ->
    #journal{}.
journal_rec(Table, Key, Value, Epoch) ->
    #journal{id = ehr_store_ids:new_id(), table = Table, row_key = Key,
             epoch = Epoch, node = node(),
             row_digest = row_digest(Key, Value),
             committed_ms = now_ms()}.

-spec row_digest(term(), term()) -> binary().
row_digest(Key, Value) ->
    ehr_hex:encode(crypto:hash(sha256, term_to_binary({Key, Value}))).

-spec now_ms() -> integer().
now_ms() ->
    os:system_time(milli_seconds).

%% ---- gen_server ---------------------------------------------------------

-spec handle_call(term(), term(), map()) -> {reply, term(), map()}.
handle_call({write, Table, Key, Value, EpochArg}, _From, State) ->
    case do_write(Table, Key, Value, EpochArg, State) of
        {ok, CE} ->
            {reply, {ok, CE}, State};
        {error, {replicas_below_N, _, _}} = E ->
            {reply, E, State#{refusals := refusals(State) + 1}};
        {error, epoch_fence} = E ->
            {reply, E, State#{refusals := refusals(State) + 1}};
        {error, R} ->
            {reply, {error, R}, State}
    end;
handle_call({read, Table, Key}, _From, State) ->
    {reply, do_read(Table, Key), State};
handle_call({claim, Scope, Kind, Key, Claimant}, _From, State) ->
    {reply, do_claim(Scope, Kind, Key, Claimant), State};
handle_call({claim_write, ClaimId, Table, KeyValue}, _From, State) ->
    {reply, do_claim_write(ClaimId, Table, KeyValue), State};
handle_call(current_epoch, _From, State) ->
    {reply, do_current_epoch(), State};
handle_call(health, _From, State) ->
    {reply, do_health(State), State};
handle_call(health_snapshot, _From, State) ->
    {reply, snapshot_map(State), State};
handle_call({digest_sweep, Table}, _From, State) ->
    {reply, do_digest_sweep(Table), State};
handle_call({scan, Table}, _From, State) ->
    {reply, do_scan(Table), State};
handle_call({fence, Reason}, _From, State) ->
    case do_fence(Reason) of
        {ok, NewCE} -> {reply, {ok, NewCE}, State#{epoch := NewCE}};
        {error, R} -> {reply, {error, R}, State}
    end;
handle_call({reconcile, Scope}, _From, State) ->
    {reply, do_reconcile(Scope), State};
handle_call({set_degraded, Flag}, _From, State) ->
    {reply, do_set_degraded(Flag), State};
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_call}, State}.

-spec refusals(map()) -> non_neg_integer().
refusals(State) -> maps:get(refusals, State, 0).

-spec handle_cast(term(), map()) -> {noreply, map()}.
handle_cast(_Msg, State) ->
    {noreply, State}.

-spec handle_info(term(), map()) -> {noreply, map()}.
handle_info(_Info, State) ->
    {noreply, State}.

-spec terminate(term(), map()) -> ok.
terminate(_Reason, _State) ->
    ok.

-spec code_change(term(), map(), term()) -> {ok, map()}.
code_change(_Vsn, State, _Extra) ->
    {ok, State}.

%% ---- write path (ADR-0006 rules 1-2; storage design §4/§7) --------------

-spec do_write(atom(), term(), term(), term(), map()) ->
    {ok, non_neg_integer()} | {error, term()}.
do_write(Table, Key0, Value, EpochArg, State) ->
    case guard_table(Table) of
        ok ->
            Key = resolve_key(Key0),
            Expected = epoch_expected(EpochArg, maps:get(epoch, State)),
            Floor = maps:get(floor_n, State),
            Res = mnesia:transaction(fun() ->
                case fence_check(Expected) of
                    {ok, CE} ->
                        case floor_check(Table, Floor) of
                            ok ->
                                JR = journal_rec(Table, Key, Value, CE),
                                ok = mnesia:write({Table, Key, Value}),
                                ok = mnesia:write({write_journal,
                                                   JR#journal.id, JR}),
                                {ok, CE};
                            {error, R} ->
                                mnesia:abort(R)
                        end;
                    {error, R} ->
                        mnesia:abort(R)
                end
            end),
            map_txn(Res);
        {error, R} ->
            {error, R}
    end.

-spec resolve_key(term()) -> term().
resolve_key(undefined) -> ehr_store_ids:new_id();
resolve_key(Key) -> Key.

-spec epoch_expected(term(), non_neg_integer()) -> term().
epoch_expected(undefined, Cached) -> Cached;
epoch_expected(Epoch, _Cached) -> Epoch.

-spec fence_check(term()) -> {ok, non_neg_integer()} | {error, epoch_fence}.
fence_check(Expected) ->
    case mnesia:read({epoch_state, ?EPOCH_KEY}) of
        [Row] ->
            E = row_value(Row),
            CE = E#epoch_state.current_epoch,
            case (Expected =:= undefined orelse Expected =:= CE)
                 andalso not E#epoch_state.degraded of
                true -> {ok, CE};
                false -> {error, epoch_fence}
            end;
        _ ->
            {error, epoch_fence}
    end.

-spec floor_check(atom(), pos_integer()) -> ok | {error, term()}.
floor_check(Table, Floor) ->
    CommitSet = mnesia:table_info(Table, where_to_commit),
    Attached = length(CommitSet),
    Active = active_count(mnesia:table_info(Table, where_to_write),
                          Attached),
    case Attached >= Floor andalso Active >= Floor of
        true -> ok;
        false -> {error, {replicas_below_N, Attached, Active}}
    end.

-spec active_count(term(), non_neg_integer()) -> non_neg_integer().
active_count(L, _Attached) when is_list(L) -> length(L);
active_count(A, Attached) when is_atom(A) -> Attached;
active_count(_, Attached) -> Attached.

-spec guard_table(atom()) -> ok | {error, unknown_table}.
guard_table(Table) ->
    case lists:member(Table, ?ALL_TABLES) of
        true -> ok;
        false -> {error, unknown_table}
    end.

-spec map_txn({atomic, term()} | {aborted, term()}) ->
    {ok, non_neg_integer()} | ok | {error, term()}.
map_txn({atomic, {ok, CE}}) -> {ok, CE};
map_txn({atomic, ok}) -> ok;
map_txn({aborted, {replicas_below_N, _, _} = E}) -> {error, E};
map_txn({aborted, epoch_fence}) -> {error, epoch_fence};
map_txn({aborted, R}) -> {error, R}.

%% ---- read / claim paths --------------------------------------------------

-spec do_read(atom(), term()) -> {ok, term()} | {error, not_found}.
do_read(Table, Key) ->
    Res = mnesia:transaction(fun() ->
        case mnesia:read({Table, Key}) of
            [Row] -> {ok, row_value(Row)};
            _ -> {error, not_found}
        end
    end),
    case Res of
        {atomic, R} -> R;
        {aborted, R} -> {error, R}
    end.

-spec row_value(tuple()) -> term().
row_value(Row) when tuple_size(Row) =:= 3 -> element(3, Row);
row_value(Row) -> Row.

-spec do_claim(binary(), binary(), term(), term()) ->
    ok | {error, already_claimed} | {error, epoch_fence}.
do_claim(Scope, Kind, Key, Claimant) ->
    Res = mnesia:transaction(fun() ->
        ClaimKey = {Scope, Kind, Key},
        case fence_check(undefined) of
            {ok, CE} ->
                case mnesia:read({claims, ClaimKey}) of
                    [] ->
                        C = #claim{scope = Scope, kind = Kind, key = Key,
                                   claimant = Claimant, epoch = CE,
                                   created_ms = now_ms(), payload = undefined},
                        JR = journal_rec(claims, ClaimKey, C, CE),
                        ok = mnesia:write({claims, ClaimKey, C}),
                        ok = mnesia:write({write_journal, JR#journal.id, JR}),
                        ok;
                    _ ->
                        mnesia:abort(already_claimed)
                end;
            {error, R} ->
                mnesia:abort(R)
        end
    end),
    case Res of
        {atomic, ok} -> ok;
        {aborted, already_claimed} -> {error, already_claimed};
        {aborted, epoch_fence} -> {error, epoch_fence};
        {aborted, R} -> {error, R}
    end.

-spec do_claim_write(binary(), atom(), {term(), term()}) ->
    ok | {error, claim_conflict} | {error, epoch_fence}.
do_claim_write(ClaimId, Table, {Key, Value}) ->
    case guard_table(Table) of
        ok ->
            Res = mnesia:transaction(fun() ->
                case fence_check(undefined) of
                    {ok, CE} ->
                        case mnesia:read({claims, ClaimId}) of
                            [] ->
                                C = #claim{scope = <<"claim">>,
                                           kind = atom_to_binary(Table, utf8),
                                           key = ClaimId, claimant = node(),
                                           epoch = CE, created_ms = now_ms(),
                                           payload = {Key, Value}},
                                JR = journal_rec(Table, Key, Value, CE),
                                ok = mnesia:write({claims, ClaimId, C}),
                                ok = mnesia:write({Table, Key, Value}),
                                ok = mnesia:write({write_journal,
                                                   JR#journal.id, JR}),
                                ok;
                            _ ->
                                mnesia:abort(claim_conflict)
                        end;
                    {error, R} ->
                        mnesia:abort(R)
                end
            end),
            case Res of
                {atomic, ok} -> ok;
                {aborted, claim_conflict} -> {error, claim_conflict};
                {aborted, epoch_fence} -> {error, epoch_fence};
                {aborted, R} -> {error, R}
            end;
        {error, R} ->
            {error, R}
    end.

%% ---- epoch / fence / reconcile (operator paths) -------------------------

-spec do_current_epoch() -> non_neg_integer().
do_current_epoch() ->
    Res = mnesia:transaction(fun() ->
        case mnesia:read({epoch_state, ?EPOCH_KEY}) of
            [Row] ->
                E = row_value(Row),
                E#epoch_state.current_epoch;
            _ -> 0
        end
    end),
    case Res of
        {atomic, CE} -> CE;
        _ -> 0
    end.

-spec do_fence(binary()) -> {ok, non_neg_integer()} | {error, term()}.
do_fence(Reason) ->
    Res = mnesia:transaction(fun() ->
        case mnesia:read({epoch_state, ?EPOCH_KEY}) of
            [Row] ->
                E = row_value(Row),
                NewCE = E#epoch_state.current_epoch + 1,
                Row2 = E#epoch_state{current_epoch = NewCE,
                                     last_fence_ms = now_ms(),
                                     last_fence_reason = Reason,
                                     degraded = false},
                JR = journal_rec(epoch_state, ?EPOCH_KEY, Row2, NewCE),
                ok = mnesia:write({epoch_state, ?EPOCH_KEY, Row2}),
                ok = mnesia:write({write_journal, JR#journal.id, JR}),
                {ok, NewCE};
            _ ->
                mnesia:abort(epoch_row_missing)
        end
    end),
    case Res of
        {atomic, {ok, CE}} -> {ok, CE};
        {aborted, R} -> {error, R}
    end.

-spec do_set_degraded(boolean()) -> ok.
do_set_degraded(Flag) ->
    Res = mnesia:transaction(fun() ->
        case mnesia:read({epoch_state, ?EPOCH_KEY}) of
            [Row] ->
                E = row_value(Row),
                ok = mnesia:write({epoch_state, ?EPOCH_KEY,
                                   E#epoch_state{degraded = Flag}}),
                ok;
            _ ->
                ok
        end
    end),
    case Res of
        {atomic, ok} -> ok;
        _ -> ok
    end.

-spec do_reconcile(binary()) -> {ok, map()} | {error, term()}.
do_reconcile(Scope) ->
    case do_fence(<<"reconcile:", Scope/binary>>) of
        {ok, NewCE} ->
            {Replayed, Present, Conflicts} =
                lists:foldl(fun(J, {Rp, Pr, Cf}) ->
                    classify_journal_rec(J, NewCE, Rp, Pr, Cf)
                end, {0, 0, 0}, journal_recs()),
            ok = do_set_degraded(false),
            {ok, #{scope => Scope, epoch => NewCE, replayed => Replayed,
                   present => Present, conflicts => Conflicts}};
        {error, R} ->
            {error, R}
    end.

-spec journal_recs() -> [#journal{}].
journal_recs() ->
    Res = mnesia:transaction(fun() ->
        mnesia:foldl(fun({write_journal, _K, V}, Acc) -> [V | Acc];
                     (_, Acc) -> Acc end, [], write_journal)
    end),
    case Res of
        {atomic, L} -> L;
        _ -> []
    end.

-spec classify_journal_rec(#journal{}, non_neg_integer(),
                           non_neg_integer(), non_neg_integer(),
                           non_neg_integer()) ->
    {non_neg_integer(), non_neg_integer(), non_neg_integer()}.
classify_journal_rec(J, NewCE, Rp, Pr, Cf) ->
    Table = J#journal.table,
    Key = J#journal.row_key,
    Expected = J#journal.row_digest,
    case mnesia:read({Table, Key}) of
        [Row] ->
            case row_digest(Key, row_value(Row)) of
                Expected -> {Rp, Pr + 1, Cf};
                _ -> {Rp, Pr, Cf + 1}
            end;
        [] ->
            case mirror_content(Table, Key) of
                {ok, Value} ->
                    case row_digest(Key, Value) of
                        Expected ->
                            case replay_row(Table, Key, Value, NewCE) of
                                ok -> {Rp + 1, Pr, Cf};
                                {error, _} -> {Rp, Pr, Cf + 1}
                            end;
                        _ ->
                            {Rp, Pr, Cf + 1}
                    end;
                error ->
                    {Rp, Pr, Cf + 1}
            end;
        _ ->
            {Rp, Pr, Cf + 1}
    end.

-spec replay_row(atom(), term(), term(), non_neg_integer()) ->
    ok | {error, term()}.
replay_row(Table, Key, Value, NewCE) ->
    Res = mnesia:transaction(fun() ->
        case fence_check(NewCE) of
            {ok, CE} ->
                JR = journal_rec(Table, Key, Value, CE),
                ok = mnesia:write({Table, Key, Value}),
                ok = mnesia:write({write_journal, JR#journal.id, JR}),
                {ok, CE};
            {error, R} ->
                mnesia:abort(R)
        end
    end),
    map_txn(Res).

%% ---- mirror content (replay source; storage design §6.3) ----------------

-spec mirror_content(atom(), term()) -> {ok, term()} | error.
mirror_content(Table, Key) ->
    Path = filename:join(normalize_str(app_env(mirror_dir, "mirror")),
                         ?MIRROR_FILE),
    case file:read_file(Path) of
        {ok, Bin} ->
            KeyHex = ehr_hex:encode(term_to_binary(Key)),
            TableBin = atom_to_binary(Table, utf8),
            Lines = binary:split(Bin, <<"\n">>, [global, trim]),
            scan_mirror_lines(Lines, TableBin, KeyHex);
        {error, _} ->
            error
    end.

-spec scan_mirror_lines([binary()], binary(), binary()) ->
    {ok, term()} | error.
scan_mirror_lines([], _TableBin, _KeyHex) ->
    error;
scan_mirror_lines([L | T], TableBin, KeyHex) ->
    case ehr_json:decode(L) of
        {ok, M} ->
            case maps:get(<<"table">>, M, undefined) of
                TableBin ->
                    case maps:get(<<"row_key_hex">>, M, undefined) of
                        KeyHex ->
                            case maps:get(<<"row_value_hex">>, M, undefined) of
                                VHex when is_binary(VHex) ->
                                    {ok, binary_to_term(ehr_hex:decode(VHex))};
                                _ ->
                                    scan_mirror_lines(T, TableBin, KeyHex)
                            end;
                        _ ->
                            scan_mirror_lines(T, TableBin, KeyHex)
                    end;
                _ ->
                    scan_mirror_lines(T, TableBin, KeyHex)
            end;
        {error, _} ->
            scan_mirror_lines(T, TableBin, KeyHex)
    end.

%% ---- digest sweep / health (read-only; rule 7 / TB-4) -------------------

-spec do_digest_sweep(atom()) -> {ok, binary()} | {error, term()}.
do_digest_sweep(Table) ->
    Res = mnesia:transaction(fun() ->
        Rows = mnesia:foldl(fun({T, K, V}, Acc) when T =:= Table ->
                                [{K, V} | Acc];
                            (_, Acc) ->
                                Acc
                            end, [], Table),
        Sorted = lists:sort(Rows),
        Digests = [row_digest(K, V) || {K, V} <- Sorted],
        {ok, ehr_hex:encode(crypto:hash(sha256,
                                        iolist_to_binary(Digests)))}
    end),
    case Res of
        {atomic, {ok, Hex}} -> {ok, Hex};
        {aborted, R} -> {error, R}
    end.

-spec do_scan(atom()) -> [{term(), term()}].
do_scan(Table) ->
    Res = mnesia:transaction(fun() ->
        Rows = mnesia:foldl(fun({T, K, V}, Acc) when T =:= Table ->
                                [{K, V} | Acc];
                            (_, Acc) ->
                                Acc
                            end, [], Table),
        lists:sort(Rows)
    end),
    case Res of
        {atomic, L} -> L;
        _ -> []
    end.

-spec do_health(map()) -> map().
do_health(State) ->
    Cache = maps:get(cache, State),
    case ets:lookup(Cache, snapshot) of
        [{_, Map}] -> Map;
        [] -> snapshot_map(State)
    end.

-spec snapshot_map(map()) -> map().
snapshot_map(State) ->
    CE = maps:get(epoch, State),
    Floor = maps:get(floor_n, State),
    Nodes = maps:get(nodes, State),
    WTC = safe_table_info(kv_config, where_to_commit),
    WTW = safe_table_info(kv_config, where_to_write),
    Attached = length(WTC),
    Active = active_count(WTW, Attached),
    Heads = maps:from_list([{T, sweep_hex(T)} || T <- ?DATA_TABLES]),
    Alarms = alarms(State, Nodes, WTC),
    #{epoch => CE, floor_n => Floor, configured => Nodes,
      attached => Attached, active => Active,
      where_to_write => WTW, where_to_commit => WTC,
      digest_heads => Heads,
      schema_running => mnesia:system_info(is_running),
      alarms => Alarms,
      refusals => refusals(State)}.

-spec sweep_hex(atom()) -> binary().
sweep_hex(Table) ->
    case do_digest_sweep(Table) of
        {ok, Hex} -> Hex;
        {error, _} -> <<0>>
    end.

-spec safe_table_info(atom(), atom()) -> term().
safe_table_info(Table, Key) ->
    try mnesia:table_info(Table, Key) of
        V -> V
    catch
        _:E -> {error, E}
    end.

-spec alarms(map(), [node()], term()) -> [atom()].
alarms(State, Nodes, WTC) ->
    Committed = committed_nodes(WTC),
    Gap = Nodes -- Committed,
    Base = case Gap of
               [] -> [];
               _ -> [replica_gap]
           end,
    RefAlarm = case refusals(State) > app_env(refusal_alarm_threshold, 10) of
                   true -> [write_refusals];
                   false -> []
               end,
    LagAlarm = case mirror_lag() > app_env(mirror_lag_threshold, 100) of
                   true -> [mirror_lag];
                   false -> []
               end,
    DegAlarm = case degraded_flag() of
                   true -> [degraded];
                   false -> []
               end,
    Base ++ RefAlarm ++ LagAlarm ++ DegAlarm.

-spec committed_nodes([term()]) -> [node()].
committed_nodes(L) -> [N || {N, _} <- L].

-spec mirror_lag() -> non_neg_integer().
mirror_lag() ->
    Res = mnesia:transaction(fun() ->
        Ids = mnesia:foldl(fun({write_journal, _K, J}, Acc) ->
                               [J#journal.id | Acc];
                           (_, Acc) ->
                               Acc
                           end, [], write_journal),
        Last = case mnesia:read({mirror_state, ?MIRROR_SCOPE}) of
                   [Row] ->
                       case row_value(Row) of
                           #mirror_state{last_journal_id = Id} -> Id;
                           _ -> <<>>
                       end;
                   _ -> <<>>
               end,
        max(0, length(Ids) - length([1 || Id <- Ids, Id > Last]))
    end),
    case Res of
        {atomic, L} when is_integer(L) -> L;
        _ -> 0
    end.

-spec degraded_flag() -> boolean().
degraded_flag() ->
    Res = mnesia:transaction(fun() ->
        case mnesia:read({epoch_state, ?EPOCH_KEY}) of
            [Row] ->
                E = row_value(Row),
                E#epoch_state.degraded;
            _ -> false
        end
    end),
    case Res of
        {atomic, D} -> D;
        _ -> false
    end.