#!/usr/bin/env escript
%% ACC-EHERMES-001 r1 — dynamic contract checks against a running ehermes node.
%% Contract source: ADR-0006 write-path rules 1-7 (names fixed pre-build).
%% Test hooks the store must expose (suite README "test contract" section):
%%   write/3 (rule-1 shape), write/4 (explicit epoch), current_epoch/0,
%%   new_id/0 (uuidv7), claim_write/3, read/2, health/0.
%% Any divergence (undef, bad arity, unexpected shape) is a FAIL row:
%% divergence between implemented behaviour and a rule is a change request,
%% never a silent pass.

main([NodeStr | _]) ->
    Node = list_to_atom(NodeStr),
    Rows = case net_adm:ping(Node) of
        pong -> checks(Node);
        _    -> [dead_row(Id, NodeStr) || Id <- ids()]
    end,
    lists:foreach(fun(R) -> io:format("~s~n", [R]) end, Rows),
    ok.

ids() -> ["TS-DYN", "FW-1", "FW-2", "UI-1", "CT-1", "RP-1", "RP-2"].

dead_row(Id, NodeStr) ->
    join([Id, "dyn", "FAIL", "node unreachable (ping failed): " ++ NodeStr]).

join(L) -> string:join(L, "\t").

fmt(T) -> lists:flatten(io_lib:format("~p", [T])).

checks(Node) ->
    [safe("TS-DYN", "tree", fun() -> t_dyn(Node) end),
     safe("FW-1", "fail-closed", fun() -> fw1(Node) end),
     safe("FW-2", "fail-closed", fun() -> fw2(Node) end),
     safe("UI-1", "uuidv7", fun() -> ui1(Node) end),
     safe("CT-1", "claims", fun() -> ct1(Node) end),
     safe("RP-1", "probes", fun() -> rp1(Node) end),
     safe("RP-2", "probes", fun() -> rp2(Node) end)].

safe(Id, Family, Fun) ->
    try Fun() of
        {pass, D} -> join([Id, Family, "PASS", D]);
        {fail, D} -> join([Id, Family, "FAIL", D]);
        Other -> join([Id, Family, "FAIL", "unexpected: " ++ fmt(Other)])
    catch
        E:C -> join([Id, Family, "FAIL",
                     "exception (contract divergence — change request, not local fix): "
                     ++ fmt({E, C})])
    end.

rpc(Node, M, F, A) -> rpc:call(Node, M, F, A, 5000).

subs() -> [ehr_mnesia_sup, ehr_config_sup, ehr_model_sup, ehr_session_sup,
           ehr_tool_sup, ehr_gateway_sup, ehr_cron_sup, ehr_kanban_sup,
           ehr_skills_sup, ehr_health_sup].

t_dyn(Node) ->
    case rpc(Node, supervisor, which_children, [ehr_root_sup]) of
        {badrpc, R} -> {fail, "ehr_root_sup not queryable: " ++ fmt(R)};
        Ch ->
            Atoms = lists:append([[M || {_, _, _, M} <- C] || C <- Ch]),
            Missing = [S || S <- subs(), not lists:member(S, Atoms)],
            case Missing of
                [] -> {pass, "live root tree exposes all ten children"};
                _  -> {fail, "missing live children: " ++ fmt(Missing)}
            end
    end.

fw1(Node) ->
    case rpc(Node, ehermes_store, write, [kv_config, undefined, {acc_test, true}]) of
        {error, {replicas_below_N, _, _}} -> {pass, "write refused with replicas below N (rule 1 shape)"};
        {ok, _} -> {fail, "write ACCEPTED with replicas below N — fail-closed violated (rule 1)"};
        Other -> {fail, "unexpected write shape: " ++ fmt(Other)}
    end.

fw2(Node) ->
    case rpc(Node, ehermes_store, current_epoch, []) of
        {badrpc, R} -> {fail, "current_epoch/0 not exposed: " ++ fmt(R)};
        Cur when is_integer(Cur), Cur > 0 ->
            Stale = Cur - 1,
            case rpc(Node, ehermes_store, write, [kv_config, undefined, {acc_test, true}, Stale]) of
                {error, epoch_fence} -> {pass, "stale-epoch write rejected (rule 2)"};
                {ok, _} -> {fail, "stale-epoch write ACCEPTED — epoch fence missing (rule 2)"};
                Other -> {fail, "unexpected fence shape: " ++ fmt(Other)}
            end;
        Cur -> {fail, "epoch floor not constructible: current_epoch = " ++ fmt(Cur)}
    end.

hexnorm(X) when is_binary(X) -> binary:replace(X, <<"-">>, <<>>);
hexnorm(X) when is_list(X) -> string:remove(X, "-");
hexnorm(X) -> exit({unexpected_id_form, X}).

ishex(H) ->
    byte_size(H) == 32 andalso
        lists:all(fun(C) -> lists:member(C, "0123456789abcdefABCDEF") end, binary_to_list(H)).

ui1(Node) ->
    Ids = [rpc(Node, ehermes_store, new_id, []) || _ <- lists:seq(1, 100)],
    Hexes = [hexnorm(I) || I <- Ids],
    Bad = [H || H <- Hexes, not ishex(H)],
    case Bad of
        [_ | _] ->
            {fail, fmt(length(Bad)) ++ "/100 ids not 32-hex (uuidv7 form broken)"};
        [] ->
            BadV = [V || V <- [binary:at(H, 12) || H <- Hexes], V =/= $7],
            case BadV of
                [_ | _] ->
                    {fail, fmt(length(BadV)) ++ "/100 ids not version 7"};
                [] ->
                    Pairs = [begin
                                 <<Ms:12/binary, Rest/binary>> = H,
                                 {Ms, binary_to_integer(Rest, 16)}
                             end || H <- Hexes],
                    MsList = lists:usort([M || {M, _} <- Pairs]),
                    NonMono = [M || M <- MsList,
                                   begin
                                       Vals = [V || {M2, V} <- Pairs, M2 == M],
                                       Vals /= lists:sort(Vals)
                                   end],
                    case NonMono of
                        [] -> {pass, "100/100 ids uuidv7, monotonic within each millisecond"};
                        L -> {fail, "non-monotonic id sequences in " ++ fmt(length(L)) ++ " ms buckets"}
                    end
            end
    end.

ct1(Node) ->
    Key = <<"acc-k1">>, Claim = <<"acc-claim-1">>, Key2 = <<"acc-k2">>,
    case rpc(Node, ehermes_store, claim_write, [Claim, kv_config, {Key, <<"v1">>}]) of
        {ok} -> ct1_phase2(Node, Key, Claim, Key2);
        {ok, _} -> ct1_phase2(Node, Key, Claim, Key2);
        Other -> {fail, "claim_write refused a first write: " ++ fmt(Other)}
    end.

ct1_phase2(Node, Key, Claim, Key2) ->
    R1 = rpc(Node, ehermes_store, read, [kv_config, Key]),
    RC = rpc(Node, ehermes_store, read, [claims, Claim]),
    case {R1, RC} of
        {{error, not_found}, _} -> {fail, "row missing after claim_write (same-transaction violated)"};
        {_, {error, not_found}} -> {fail, "claim row missing after claim_write (claims not written same-transaction)"};
        _ ->
            case rpc(Node, ehermes_store, claim_write, [Claim, kv_config, {Key2, <<"v2">>}]) of
                {ok} -> {fail, "duplicate ClaimId ACCEPTED — uniqueness not enforced transactionally (rule 4)"};
                {ok, _} -> {fail, "duplicate ClaimId ACCEPTED — uniqueness not enforced transactionally (rule 4)"};
                {error, _} ->
                    case rpc(Node, ehermes_store, read, [kv_config, Key2]) of
                        {error, not_found} -> {pass, "duplicate claim refused, no partial row (rule 4)"};
                        Survived -> {fail, "partial row survived refused transaction: " ++ fmt(Survived)}
                    end;
                Other -> {fail, "unexpected duplicate-claim shape: " ++ fmt(Other)}
            end
    end.

keystr(K) when is_atom(K) -> atom_to_list(K);
keystr(K) when is_binary(K) -> binary_to_list(K);
keystr(K) -> fmt(K).

rp1(Node) ->
    case rpc(Node, ehermes_store, health, []) of
        {badrpc, R} -> {fail, "health/0 not exposed: " ++ fmt(R)};
        H when is_map(H) -> need([string:lowercase(keystr(K)) || K <- maps:keys(H)]);
        H when is_list(H) -> need([string:lowercase(keystr(K)) || K <- H]);
        Other -> {fail, "unexpected health shape: " ++ fmt(Other)}
    end.

need(KS) ->
    Required = ["where_to_write", "where_to_commit", "digest"],
    Missing = [R || R <- Required,
                    not lists:any(fun(K) -> string:find(K, R) =/= nomatch end, KS)],
    case Missing of
        [] -> {pass, "health exposes where_to_write/where_to_commit + row digests (rule 6)"};
        _ -> {fail, "health missing: " ++ fmt(Missing)}
    end.

rp2(Node) ->
    T0 = rpc(Node, mnesia, system_info, [tables]),
    H0 = rpc(Node, ehermes_store, health, []),
    [rpc(Node, ehermes_store, health, []) || _ <- lists:seq(1, 20)],
    T1 = rpc(Node, mnesia, system_info, [tables]),
    H1 = rpc(Node, ehermes_store, health, []),
    Run = rpc(Node, mnesia, system_info, [is_running]),
    case {Run, T0 == T1, H0 == H1} of
        {true, true, true} -> {pass, "20 probe loads: schema running, tables unchanged, row digests stable (rule 7)"};
        {false, _, _} -> {fail, "schema not running after probe load"};
        {_, false, _} -> {fail, "table set changed under probe load"};
        {_, _, false} -> {fail, "row digests changed under probe load (probe is not read-only)"}
    end.
