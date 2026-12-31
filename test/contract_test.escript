#!/usr/bin/env escript
%% Coder-local contract test for the build leg (test/ surface, DCS r1 R4).
%% The acceptance suite lives in qa/ and is owned by the quality lane (org:D-058);
%% this script only exercises the implemented contract on a disposable node.
main([Repo, Dir]) ->
    code:add_pathsa([filename:join(Repo, "ebin")]),
    ok = filelib:ensure_dir(filename:join(Dir, "x")),
    application:set_env(ehermes, mnesia_dir, Dir),
    application:set_env(ehermes, replica_floor, 2),
    application:set_env(ehermes, mirror_dir, filename:join(Dir, "mirror")),
    application:set_env(ehermes, mirror_interval_ms, 3600000),
    application:set_env(ehermes, divergence_poll_ms, 3600000),
    application:set_env(ehermes, cron_tick_ms, 3600000),
    ok = application:start(ehermes),
    Fails = run_checks(),
    io:format("contract test: ~p failure(s)~n", [Fails]),
    erlang:halt(case Fails of 0 -> 0; _ -> 1 end).

run_checks() ->
    Checks = [{tree, fun tree/0},
              {fail_closed_refusal, fun fail_closed/0},
              {uuidv7, fun uuidv7/0},
              {epoch_row_shape, fun epoch_shape/0},
              {claims, fun claims/0},
              {epoch_fence, fun fence/0},
              {probes_readonly_stable, fun probes/0},
              {session_temporary, fun session_temporary/0},
              {json_ctrl_escape, fun json_ctrl/0}],
    lists:foldl(fun({Name, Fun}, Acc) ->
        case Fun() of
            ok ->
                io:format("PASS ~s~n", [Name]),
                Acc;
            {fail, Detail} ->
                io:format("FAIL ~s: ~s~n", [Name, Detail]),
                Acc + 1
        end
    end, 0, Checks).

tree() ->
    case supervisor:which_children(ehr_root_sup) of
        Ch when is_list(Ch) ->
            Subs = [ehr_mnesia_sup, ehr_config_sup, ehr_model_sup,
                    ehr_session_sup, ehr_tool_sup, ehr_gateway_sup,
                    ehr_cron_sup, ehr_kanban_sup, ehr_skills_sup,
                    ehr_health_sup],
            Atoms = lists:append([M || {_, _, _, M} <- Ch]),
            case [S || S <- Subs, not lists:member(S, Atoms)] of
                [] -> ok;
                Missing -> {fail, "missing live subtrees: " ++ fmt(Missing)}
            end;
        Other ->
            {fail, "which_children: " ++ fmt(Other)}
    end.

fail_closed() ->
    case ehermes_store:write(kv_config, <<"contract/fw1">>, {contract, true}) of
        {error, {replicas_below_N, 1, 1}} -> ok;
        {ok, _} -> {fail, "write ACCEPTED below floor N — fail-closed violated"};
        Other -> {fail, "unexpected shape: " ++ fmt(Other)}
    end.

uuidv7() ->
    Ids = [ehermes_store:new_id() || _ <- lists:seq(1, 100)],
    Bad = [I || I <- Ids, not (is_binary(I) andalso byte_size(I) =:= 16)],
    case Bad of
        [_ | _] -> {fail, fmt(length(Bad)) ++ "/100 ids not 16-byte binaries"};
        [] ->
            BadV = [I || I <- Ids, (binary:at(I, 6) bsr 4) =/= 7],
            case BadV of
                [_ | _] -> {fail, fmt(length(BadV)) ++ "/100 not version 7"};
                [] ->
                    Ts = [begin <<T:48, _/binary>> = I, T end || I <- Ids],
                    case Ts =:= lists:sort(Ts) of
                        true -> ok;
                        false -> {fail, "ts-prefix not monotonic"}
                    end
            end
    end.

epoch_shape() ->
    case ehermes_store:read(epoch_state, epoch) of
        {ok, T} when tuple_size(T) >= 4, is_integer(element(3, T)),
                     element(4, T) =:= 2 ->
            ok;
        {ok, T} -> {fail, "epoch row shape: " ++ fmt(T)};
        Other -> {fail, "epoch_state unreadable: " ++ fmt(Other)}
    end.

claims() ->
    Scope = <<"contract">>, Kind = <<"k">>, Key = <<"c1">>,
    Claimant = {contract, <<"t_c9fe8ef1">>},
    CKey = {Scope, Kind, Key},
    case ehermes_store:claim(Scope, Kind, Key, Claimant) of
        ok ->
            case ehermes_store:read(claims, CKey) of
                {ok, T} when tuple_size(T) >= 5, element(5, T) =:= Claimant ->
                    case ehermes_store:claim(Scope, Kind, Key,
                                             {contract, <<"other">>}) of
                        {error, already_claimed} ->
                            case ehermes_store:read(claims, CKey) of
                                {ok, T2} when element(5, T2) =:= Claimant -> ok;
                                Other -> {fail, "first claimant overwritten: " ++ fmt(Other)}
                            end;
                        Other -> {fail, "duplicate claim accepted: " ++ fmt(Other)}
                    end;
                Other -> {fail, "claim row unreadable: " ++ fmt(Other)}
            end;
        Other -> {fail, "claim unexpected: " ++ fmt(Other)}
    end.

fence() ->
    CE0 = ehermes_store:current_epoch(),
    case ehermes_store:fence(<<"contract-probe">>) of
        {ok, CE1} when is_integer(CE1), CE1 > CE0 ->
            case ehermes_store:read(epoch_state, epoch) of
                {ok, T} when element(3, T) =:= CE1 ->
                    case ehermes_store:write(kv_config, <<"contract/stale">>,
                                             {x}, CE0) of
                        {error, epoch_fence} -> ok;
                        Other -> {fail, "stale-epoch write shape: " ++ fmt(Other)}
                    end;
                Other -> {fail, "epoch not persisted: " ++ fmt(Other)}
            end;
        Other -> {fail, "fence shape: " ++ fmt(Other)}
    end.

probes() ->
    H0 = ehermes_store:health_snapshot(),
    Keys = [atom_to_list(K) || K <- maps:keys(H0)],
    Required = ["where_to_write", "where_to_commit", "digest"],
    Missing = [R || R <- Required,
                    not lists:any(fun(K) ->
                        string:find(K, R) =/= nomatch end, Keys)],
    case Missing of
        [_ | _] -> {fail, "health_snapshot missing: " ++ fmt(Missing)};
        [] ->
            _ = [ehermes_store:health_snapshot() || _ <- lists:seq(1, 20)],
            H1 = ehermes_store:health_snapshot(),
            D0 = digest_pairs(H0),
            D1 = digest_pairs(H1),
            T0 = mnesia:system_info(tables),
            _ = [ehermes_store:health_snapshot() || _ <- lists:seq(1, 20)],
            T1 = mnesia:system_info(tables),
            Run = mnesia:system_info(is_running),
            case {T0 =:= T1, D0 =:= D1, D0 =/= [], Run} of
                {true, true, true, yes} -> ok;
                {false, _, _, _} -> {fail, "table set changed under probes"};
                {_, false, _, _} -> {fail, "digest heads changed under probes"};
                {_, _, false, _} -> {fail, "no digest keys in health_snapshot"};
                {_, _, _, _} -> {fail, "schema not running after probe load"}
            end
    end.

digest_pairs(H) when is_map(H) ->
    [{K, maps:get(K, H)} || K <- maps:keys(H),
     string:find(string:lowercase(atom_to_list(K)), "digest") =/= nomatch];
digest_pairs(_) -> [].

session_temporary() ->
    Id = <<"contract-session-1">>,
    case ehr_session_sup:start_session([Id, <<"default">>]) of
        {ok, Pid} when is_pid(Pid) ->
            true = erlang:exit(Pid, kill),
            timer:sleep(50),
            case whereis(ehr_root_sup) of
                P when is_pid(P) ->
                    case erlang:is_process_alive(P) of
                        true -> ok;
                        false -> {fail, "root supervisor died with session"}
                    end;
                Other -> {fail, "app died with session: " ++ fmt(Other)}
            end;
        Other -> {fail, "start_session: " ++ fmt(Other)}
    end.

fmt(T) -> lists:flatten(io_lib:format("~p", [T])).

%% Regression (measured 2026-12-31, campaign prep): the control-char escape
%% clause consed three pieces separately onto the accumulator, so the final
%% lists:reverse/1 scrambled them - \n encoded as a0\u00 (invalid JSON, engine
%% 400). The clause must cons ONE element. Also pins quote/backslash escaping
%% and a decode round-trip through the canonical encoder.
json_ctrl() ->
    Cases = [{<<"\n">>, <<"\"\\u000a\"">>},
             {<<"a\nb">>, <<"\"a\\u000ab\"">>},
             {<<"\t">>, <<"\"\\u0009\"">>},
             {<<"\x1f">>, <<"\"\\u001f\"">>},
             {<<"q\"z">>, <<"\"q\\\"z\"">>},
             {<<"b\\s">>, <<"\"b\\\\s\"">>},
             {<<"plain">>, <<"\"plain\"">>}],
    Bad = [{In, Got} || {In, Want} <- Cases,
                        Got <- [ehr_json:encode_canonical(In)],
                        Got =/= Want],
    case Bad of
        [] ->
            case ehr_json:decode(ehr_json:encode_canonical(#{<<"s">> => <<"x\ny\"z">>})) of
                {ok, #{<<"s">> := <<"x\ny\"z">>}} -> ok;
                Other -> {fail, "roundtrip: " ++ fmt(Other)}
            end;
        [{In, Got} | _] ->
            {fail, "escape mismatch: " ++ fmt({In, Got})}
    end.