#!/usr/bin/env escript
%% ACC-EHERMES-001 r1 — dynamic contract checks against a running ehermes node.
%% Contract source: ADR-0006 write-path rules 1-7 + storage design doc §11
%% (docs/design/storage-mnesia-2026-12-31.md @ a269897) — the ratified callback
%% names: write/3, read/2, claim/4, new_id/0, health_snapshot/0, fence/1.
%% Runs against a DISPOSABLE test node only (fence/1 bumps epoch_state by design).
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

keystr(K) when is_atom(K) -> atom_to_list(K);
keystr(K) when is_binary(K) -> binary_to_list(K);
keystr(K) -> fmt(K).

lower_keys(Map) -> [string:lowercase(keystr(K)) || K <- maps:keys(Map)].

map_val(Map, Sub) ->
    case [maps:get(K, Map) || K <- maps:keys(Map),
              string:find(string:lowercase(keystr(K)), Sub) =/= nomatch] of
        [V | _] -> {ok, V};
        [] -> missing
    end.

%% rule 1: refusal by the service under replicas < N (storage doc §4.1 in-txn gate).
%% Strict: a topology where attached >= floor does NOT exercise refusal — that is
%% a FAIL (run against a single-node disposable target; degraded-cluster refusal
%% under chaos is the external family's job, never a silent pass here).
fw1(Node) ->
    case fw1_floor(Node) of
        {fail, _} = F -> F;
        {ok, Floor} ->
            case rpc(Node, ehermes_store, health_snapshot, []) of
                {badrpc, R} -> {fail, "health_snapshot/0 not exposed: " ++ fmt(R)};
                H when is_map(H) ->
                    case map_val(H, "attached") of
                        {ok, Attached} when is_integer(Attached) -> fw1_gate(Node, Floor, Attached);
                        missing ->
                            case map_val(H, "where_to_commit") of
                                {ok, WTCommit} when is_list(WTCommit) ->
                                    fw1_gate(Node, Floor, length(WTCommit));
                                _ -> {fail, "health_snapshot lacks attached/where_to_commit (§6.1)"}
                            end;
                        Other -> {fail, "attached not an integer: " ++ fmt(Other)}
                    end;
                Other -> {fail, "unexpected health_snapshot shape: " ++ fmt(Other)}
            end
    end.

fw1_floor(Node) ->
    case rpc(Node, ehermes_store, read, [epoch_state, epoch]) of
        {ok, T} when tuple_size(T) >= 4, is_integer(element(4, T)) -> {ok, element(4, T)};
        Other -> {fail, "epoch_state floor_n not readable (§3.7): " ++ fmt(Other)}
    end.

fw1_gate(Node, Floor, Attached) ->
    if
        Attached >= Floor ->
            {fail, "refusal path not exercisable on this topology (attached " ++ fmt(Attached) ++
                   " >= floor " ++ fmt(Floor) ++ ") — run against a single-node disposable target;"
                   ++ " degraded-cluster refusal is the external chaos family"};
        true ->
            case rpc(Node, ehermes_store, write, [kv_config, <<"acc/fw1">>, {acc_test, true}]) of
                {error, {replicas_below_N, _, _}} -> {pass, "write refused with replicas below N (rule 1 shape, §4.1 in-txn gate)"};
                {ok, _} -> {fail, "write ACCEPTED with replicas below N — fail-closed violated (rule 1)"};
                Other -> {fail, "unexpected write shape: " ++ fmt(Other)}
            end
    end.

%% rule 2 deterministic half: fence issues a fresh epoch and it persists (TB-5,
%% §6.3 step 1). The stale-epoch REJOIN refusal half is the external chaos
%% family (storage doc §4.2/§9, F2/F3/F4 countermeasure) — cited in MANIFEST.
fw2(Node) ->
    case rpc(Node, ehermes_store, read, [epoch_state, epoch]) of
        {ok, T} when tuple_size(T) >= 3, is_integer(element(3, T)) ->
            CE0 = element(3, T),
            case rpc(Node, ehermes_store, fence, [<<"acc-probe">>]) of
                {ok, CE1} when is_integer(CE1), CE1 > CE0 ->
                    case rpc(Node, ehermes_store, read, [epoch_state, epoch]) of
                        {ok, T2} when tuple_size(T2) >= 3, element(3, T2) == CE1 ->
                            {pass, "fence issued fresh epoch " ++ fmt(CE0) ++ "->" ++ fmt(CE1) ++
                                   ", persisted in epoch_state (TB-5); stale-rejoin refusal = external chaos family"};
                        Other -> {fail, "epoch_state not advanced after fence: " ++ fmt(Other)}
                    end;
                {ok, CE1} -> {fail, "fence did not advance epoch (stayed " ++ fmt(CE1) ++ ")"};
                Other -> {fail, "fence/1 unexpected shape: " ++ fmt(Other)}
            end;
        Other -> {fail, "epoch_state row not readable (record shape divergence?): " ++ fmt(Other)}
    end.

%% rule 3: uuidv7 — storage doc §5: 16-byte binary <<Ts:48, 7:4, ...>>;
%% F14 lesson: test ORDERING (ts-prefix non-decreasing), not just length.
ui1(Node) ->
    Ids = [rpc(Node, ehermes_store, new_id, []) || _ <- lists:seq(1, 100)],
    Bad = [I || I <- Ids, not (is_binary(I) andalso byte_size(I) == 16)],
    case Bad of
        [_ | _] ->
            {fail, fmt(length(Bad)) ++ "/100 ids not 16-byte binaries (§5 form broken)"};
        [] ->
            BadV = [I || I <- Ids, (binary:at(I, 6) bsr 4) =/= 7],
            case BadV of
                [_ | _] ->
                    {fail, fmt(length(BadV)) ++ "/100 ids not version 7 (nibble check §5)"};
                [] ->
                    Ts = [begin <<T:48, _/binary>> = I, T end || I <- Ids],
                    case Ts == lists:sort(Ts) of
                        true -> {pass, "100/100 ids uuidv7 16-byte, ts-prefix non-decreasing (F13/F14)"};
                        false -> {fail, "ts-prefix not monotonic across 100 mints (F14 trap class)"}
                    end
            end
    end.

%% rule 4: id-keyed claims — storage doc §3.5 (tuple key {Scope,Kind,Key}), §11
%% claim/4 -> ok | {error, already_claimed}. Transaction-abort atomicity of the
%% claims+row pair (TB-2, F27 kill-mid-write) is the external chaos family.
ct1(Node) ->
    Scope = <<"acc">>, Kind = <<"k1">>, Key = <<"acc-claim-1">>,
    Claimant = {acc, <<"t_fdf417fb">>},
    CKey = {Scope, Kind, Key},
    case rpc(Node, ehermes_store, claim, [Scope, Kind, Key, Claimant]) of
        ok -> ct1_phase2(Node, CKey, Claimant);
        {error, already_claimed} -> {fail, "claim refused on a disposable node with no prior claim (state divergence?)"};
        Other -> {fail, "claim/4 unexpected shape: " ++ fmt(Other)}
    end.

ct1_phase2(Node, CKey, Claimant) ->
    case rpc(Node, ehermes_store, read, [claims, CKey]) of
        {ok, T} when tuple_size(T) >= 5, element(5, T) == Claimant ->
            case rpc(Node, ehermes_store, claim, [element(2, T), element(3, T), element(4, T),
                                                  {acc, <<"other">>}]) of
                {error, already_claimed} ->
                    case rpc(Node, ehermes_store, read, [claims, CKey]) of
                        {ok, T2} when tuple_size(T2) >= 5, element(5, T2) == Claimant ->
                            {pass, "duplicate claim refused, first claimant intact (§3.5); TB-2 abort atomicity = chaos family"};
                        Other -> {fail, "first claim overwritten by refused duplicate: " ++ fmt(Other)}
                    end;
                ok -> {fail, "duplicate claim ACCEPTED — uniqueness not enforced (rule 4)"};
                Other -> {fail, "unexpected duplicate-claim shape: " ++ fmt(Other)}
            end;
        {ok, T} -> {fail, "claim row missing claimant field: " ++ fmt(T)};
        Other -> {fail, "claim row not readable after ok claim (same-transaction violated?): " ++ fmt(Other)}
    end.

%% rule 6: health_snapshot (§11: map) exposes where_to_write/where_to_commit +
%% digest heads (§6.1 payload).
rp1(Node) ->
    case rpc(Node, ehermes_store, health_snapshot, []) of
        {badrpc, R} -> {fail, "health_snapshot/0 not exposed: " ++ fmt(R)};
        H when is_map(H) -> need(lower_keys(H));
        Other -> {fail, "unexpected health_snapshot shape (§11 says map): " ++ fmt(Other)}
    end.

need(KS) ->
    Required = ["where_to_write", "where_to_commit", "digest"],
    Missing = [R || R <- Required,
                    not lists:any(fun(K) -> string:find(K, R) =/= nomatch end, KS)],
    case Missing of
        [] -> {pass, "health_snapshot exposes where_to_write/where_to_commit + digest heads (rule 6)"};
        _ -> {fail, "health_snapshot missing: " ++ fmt(Missing)}
    end.

%% rule 7: probes read-only — schema still running, table set unchanged, digest
%% content stable under 20 loads (mirror/alarm keys are volatile by design; only
%% digest-bearing keys are compared). No table_info(records,status)-class call:
%% acceptance side observes via system_info + the snapshot only (F15).
rp2(Node) ->
    T0 = rpc(Node, mnesia, system_info, [tables]),
    H0 = rpc(Node, ehermes_store, health_snapshot, []),
    [rpc(Node, ehermes_store, health_snapshot, []) || _ <- lists:seq(1, 20)],
    T1 = rpc(Node, mnesia, system_info, [tables]),
    H1 = rpc(Node, ehermes_store, health_snapshot, []),
    Run = rpc(Node, mnesia, system_info, [is_running]),
    D0 = digest_pairs(H0),
    D1 = digest_pairs(H1),
    case {Run, T0 == T1, D0 == D1, D0 /= []} of
        {true, true, true, true} -> {pass, "20 probe loads: schema running, tables unchanged, digest heads stable (rule 7)"};
        {false, _, _, _} -> {fail, "schema not running after probe load"};
        {_, false, _, _} -> {fail, "table set changed under probe load"};
        {_, _, true, false} -> {fail, "no digest keys in health_snapshot — row stability unverifiable here (key presence is RP-1)"};
        {_, _, false, true} -> {fail, "digest heads changed under probe load (probe is not read-only)"}
    end.

digest_pairs(H) when is_map(H) ->
    [{K, maps:get(K, H)} || K <- maps:keys(H),
                            string:find(string:lowercase(keystr(K)), "digest") =/= nomatch];
digest_pairs(_) -> [].
