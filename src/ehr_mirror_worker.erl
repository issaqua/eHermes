-module(ehr_mirror_worker).
-behaviour(gen_server).

-include("ehermes.hrl").

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3]).

-define(SCOPE, <<"default">>).
-define(MIRROR_FILE, "journal.jsonl").

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ehr_mirror_worker}, ?MODULE, [], []).

-spec init(list()) -> {ok, term()}.
init([]) ->
    ensure_repo(),
    {ok, tick(app_env(mirror_interval_ms, 10000))}.

-spec tick(pos_integer()) -> reference().
tick(Interval) ->
    erlang:start_timer(Interval, self(), mirror_tick).

-spec app_env(atom(), term()) -> term().
app_env(Key, Default) ->
    application:get_env(ehermes, Key, Default).

-spec mirror_dir() -> string().
mirror_dir() ->
    Dir = application:get_env(ehermes, mirror_dir, "mirror"),
    case Dir of
        B when is_binary(B) -> binary_to_list(B);
        S when is_list(S) -> S
    end.

-spec ensure_repo() -> ok.
ensure_repo() ->
    Dir = mirror_dir(),
    ok = filelib:ensure_dir(filename:join(Dir, "x")),
    case filelib:is_dir(filename:join(Dir, ".git")) of
        true ->
            ok;
        false ->
            _ = os:cmd("git init -q " ++ shq(Dir) ++ " >/dev/null 2>&1"),
            ok
    end.

-spec shq(string()) -> string().
shq(S) ->
    "\"" ++ S ++ "\"".

-spec handle_call(term(), term(), term()) -> {reply, term(), term()}.
handle_call(_Request, _From, State) ->
    {reply, ok, State}.

-spec handle_cast(term(), term()) -> {noreply, term()}.
handle_cast(_Msg, State) ->
    {noreply, State}.

-spec handle_info(term(), term()) -> {noreply, term()}.
handle_info({timeout, _Ref, mirror_tick}, _State) ->
    try
        do_mirror()
    catch
        E:R ->
            error_logger:warning_msg("mirror tick failed: ~p:~p", [E, R])
    end,
    {noreply, tick(app_env(mirror_interval_ms, 10000))};
handle_info(_Info, State) ->
    {noreply, State}.

-spec terminate(term(), term()) -> ok.
terminate(_Reason, _State) ->
    ok.

-spec code_change(term(), term(), term()) -> {ok, term()}.
code_change(_Vsn, State, _Extra) ->
    {ok, State}.

-spec do_mirror() -> ok.
do_mirror() ->
    LastId = last_mirrored_id(),
    Pending = pending_recs(LastId),
    case Pending of
        [] ->
            ok;
        _ ->
            Dir = mirror_dir(),
            Values = row_values(Pending),
            Lines = [mirror_line(J,
                                 maps:get({J#journal.table, J#journal.row_key},
                                          Values, undefined))
                     || J <- Pending],
            Path = filename:join(Dir, ?MIRROR_FILE),
            ok = file:write_file(Path, Lines, [append]),
            Head = git_commit(Dir, length(Lines)),
            _ = maybe_push(Dir),
            Last = lists:last(Pending),
            update_state(Last#journal.id, Head)
    end.

-spec last_mirrored_id() -> binary().
last_mirrored_id() ->
    Res = mnesia:transaction(fun() ->
        case mnesia:read({mirror_state, ?SCOPE}) of
            [Row] ->
                M = row_val(Row),
                M#mirror_state.last_journal_id;
            _ -> <<>>
        end
    end),
    case Res of
        {atomic, Id} -> Id;
        _ -> <<>>
    end.

-spec pending_recs(binary()) -> [#journal{}].
pending_recs(LastId) ->
    Res = mnesia:transaction(fun() ->
        mnesia:foldl(fun({write_journal, _K, V}, Acc) -> [V | Acc];
                     (_, Acc) -> Acc end, [], write_journal)
    end),
    case Res of
        {atomic, L} -> [J || J <- L, J#journal.id > LastId];
        _ -> []
    end.

-spec row_values([#journal{}]) -> map().
row_values(Pendings) ->
    Res = mnesia:transaction(fun() ->
        lists:foldl(fun(J, Acc) ->
            T = J#journal.table,
            K = J#journal.row_key,
            V = case mnesia:read({T, K}) of
                    [Row] -> row_val(Row);
                    _ -> undefined
                end,
            Acc#{{T, K} => V}
        end, #{}, Pendings)
    end),
    case Res of
        {atomic, M} -> M;
        _ -> #{}
    end.

-spec mirror_line(#journal{}, term()) -> binary().
mirror_line(J, Value) ->
    Table = J#journal.table,
    Key = J#journal.row_key,
    ehr_json:encode(#{<<"id">> => ehr_hex:encode(J#journal.id),
                      <<"table">> => atom_to_binary(Table, utf8),
                      <<"row_key_hex">> =>
                          ehr_hex:encode(term_to_binary(Key)),
                      <<"row_value_hex">> =>
                          ehr_hex:encode(term_to_binary(Value)),
                      <<"epoch">> => J#journal.epoch,
                      <<"digest">> => J#journal.row_digest,
                      <<"committed_ms">> => J#journal.committed_ms,
                      <<"node">> => atom_to_binary(J#journal.node, utf8)}).

-spec row_val(tuple()) -> term().
row_val(Row) when tuple_size(Row) =:= 3 -> element(3, Row);
row_val(Row) -> Row.

-spec git_commit(string(), pos_integer()) -> binary().
git_commit(Dir, N) ->
    Q = shq(Dir),
    Msg = "journal " ++ integer_to_list(N),
    _ = os:cmd("git -C " ++ Q ++ " add -A >/dev/null 2>&1 && "
               ++ "git -C " ++ Q ++ " commit -q -m '" ++ Msg ++ "' "
               ++ ">/dev/null 2>&1"),
    Head = string:trim(os:cmd("git -C " ++ Q ++ " rev-parse HEAD 2>/dev/null")),
    list_to_binary(Head).

-spec maybe_push(string()) -> ok.
maybe_push(Dir) ->
    case app_env(mirror_push, false) of
        true ->
            _ = os:cmd("git -C " ++ shq(Dir) ++ " push >/dev/null 2>&1"),
            ok;
        false ->
            ok
    end.

-spec update_state(binary(), binary()) -> ok.
update_state(JournalId, Head) ->
    Res = mnesia:transaction(fun() ->
        Row = #mirror_state{scope = ?SCOPE, last_journal_id = JournalId,
                            git_head = Head,
                            last_push_ms = os:system_time(milli_seconds),
                            lag_rows = 0},
        ok = mnesia:write({mirror_state, ?SCOPE, Row}),
        ok
    end),
    case Res of
        {atomic, ok} -> ok;
        _ -> ok
    end.