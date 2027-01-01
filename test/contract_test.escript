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
    application:set_env(ehermes, contract_repo_root, Repo),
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
              {json_ctrl_escape, fun json_ctrl/0},
              {response_contract, fun response_contract/0}],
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

%% ---------------------------------------------------------------------------
%% Response-contract compliance check (AB-DIAGNOSIS-EHAB-2026-12-31-r1-r1 §7).
%% Two layers:
%%   units  - synthetic prompt/content shapes pinning classify/1 and comply/2
%%            (fence interior index parity, bracket-scan quote/escape state,
%%            ambiguity safety) - measured shapes taken from the committed
%%            run-001 bytes.
%%   replay - the committed arm-b-raw.jsonl bytes (sha-pinned against the
%%            campaign manifest, read-only) replayed through comply/2 with the
%%            verbatim corpus prompt, then graded by a strict mirror of
%%            campaign_lib.py (digest 71c6efba). Graders stay strict
%%            (diagnosis §6.1): asserts the 12 diagnosis delta rows flip
%%            fail->pass, the shared TL-06 r0 row recovers, semantic rows pass
%%            through byte-unchanged, and no focus-surface row regresses.
%% ---------------------------------------------------------------------------

response_contract() ->
    case rc_units() of
        ok -> rc_replay();
        {fail, D} -> {fail, "units: " ++ D}
    end.

rc_units() ->
    U = [{classify_array, fun() -> expect_classify([usr(array_prompt())], json_array) end},
         {classify_bare, fun() -> expect_classify([usr(bare_prompt())], bare_token) end},
         {classify_semantic, fun() -> expect_classify([usr(semantic_prompt())], none) end},
         {classify_empty, fun() -> expect_classify([], none) end},
         {classify_bad, fun() -> expect_classify(not_a_list, none) end},
         {classify_last_user_wins, fun() ->
             expect_classify([usr(array_prompt()), usr(semantic_prompt())], none)
          end},
         {fence_prose_before, fun() -> expect_extract(
             <<"Per section 7:\n\n```json\n[\"campaign_id\", \"corpus_item_id\"]\n```\n\nNote.">>,
             [usr(array_prompt())], <<"[\"campaign_id\", \"corpus_item_id\"]">>) end},
         {fence_prose_after, fun() -> expect_extract(
             <<"```json\n[\"a\", \"b\"]\n```\n\nSource: x">>,
             [usr(array_prompt())], <<"[\"a\", \"b\"]">>) end},
         {fence_multiline, fun() ->
             Content = <<"```json\n[\n  \"con/hermes-arr-skills\",\n  \"con/hermes-aux-routing\"\n]\n```\nNote">>,
             case ehr_response_contract:comply(Content, [usr(array_prompt())]) of
                 {New, json_array, true} ->
                     case rc_set_eq(New, [<<"con/hermes-arr-skills">>, <<"con/hermes-aux-routing">>]) of
                         pass -> ok;
                         fail -> {fail, "multiline fence set mismatch: " ++ fmt(New)}
                     end;
                 Other -> {fail, "multiline: " ++ fmt(Other)}
             end
          end},
         {fence_unclosed_skipped, fun() -> expect_unchanged(
             <<"prose ```json\n[\"a\"">>, [usr(array_prompt())]) end},
         {fence_nonstring_falls_through, fun() -> expect_unchanged(
             <<"```json\n[1, 2]\n```\nprose">>, [usr(array_prompt())]) end},
         {bracket_no_fence, fun() -> expect_extract(
             <<"The answer is [\"x\", \"y\"] sorted.">>, [usr(array_prompt())],
             <<"[\"x\", \"y\"]">>) end},
         {bracket_ambiguous_two, fun() -> expect_unchanged(
             <<"first [\"a\"] and second [\"b\"]">>, [usr(array_prompt())]) end},
         {bracket_invalid_json, fun() -> expect_unchanged(
             <<"prose [oops] more">>, [usr(array_prompt())]) end},
         {bracket_escaped_quote, fun() -> expect_extract(
             <<"text [\"a\\\"b\", \"c\"] tail">>, [usr(array_prompt())],
             <<"[\"a\\\"b\", \"c\"]">>) end},
         {bare_backtick_wrap, fun() -> expect_extract(
             <<"`uuidv7`">>, [usr(bare_prompt())], <<"uuidv7">>) end},
         {bare_fence_wrap, fun() -> expect_extract(
             <<"```json\nuuidv7\n```">>, [usr(bare_prompt())], <<"uuidv7">>) end},
         {bare_multiline_fence_unchanged, fun() -> expect_unchanged(
             <<"```json\nline1\nline2\n```">>, [usr(bare_prompt())]) end},
         {bare_prose_backtick_unchanged, fun() -> expect_unchanged(
             <<"The token is `uuidv7` indeed.">>, [usr(bare_prompt())]) end},
         {bare_already_bare_unchanged, fun() -> expect_unchanged(<<"uuidv7">>, [usr(bare_prompt())]) end},
         {semantic_fenced_untouched, fun() -> expect_unchanged(
             <<"```json\n[\"x\"]\n```\nexplanation">>, [usr(semantic_prompt())]) end},
         {array_already_bare_unchanged, fun() -> expect_unchanged(
             <<"[\"a\", \"b\"]">>, [usr(array_prompt())]) end}],
    Bad = lists:foldl(fun({Name, Fun}, Acc) ->
        case Fun() of
            ok -> Acc;
            {fail, D} -> io:format("  rc_unit FAIL ~s: ~s~n", [Name, D]), Acc + 1
        end
    end, 0, U),
    case Bad of
        0 -> ok;
        N -> {fail, integer_to_list(N) ++ " unit shape(s) failed"}
    end.

rc_replay() ->
    Repo = application:get_env(ehermes, contract_repo_root, "."),
    CampPath = filename:join(Repo, "ledger/EHAB-2026-12-31-r1/MANIFEST.json"),
    RawPath = filename:join(Repo, "ledger/EHAB-2026-12-31-r1/artefacts/arm-b-raw.jsonl"),
    CorpusManifest = filename:join(Repo, "corpus/MANIFEST.json"),
    with_file(CampPath, fun(CampBin) ->
        with_file(RawPath, fun(RawBin) ->
            case ehr_json:decode(CampBin) of
                {ok, Camp} ->
                    case verify_pins(Camp, RawBin, CorpusManifest) of
                        ok -> rc_focus_replay(Repo, RawBin);
                        {fail, D} -> {fail, "pins: " ++ D}
                    end;
                {error, R} -> {fail, "campaign manifest decode: " ++ fmt(R)}
            end
        end, fun(R) -> {fail, "arm-b-raw read: " ++ R} end)
    end, fun(R) -> {fail, "campaign manifest read: " ++ R} end).

verify_pins(Camp, RawBin, CorpusManifestPath) ->
    CorpusWant = rc_get(Camp, [<<"corpus">>, <<"manifest_sha256">>]),
    Artefacts = rc_get(Camp, [<<"artefacts">>]),
    RawWant = rc_artefact_sha(Artefacts, <<"arm-b-raw.jsonl">>),
    with_file(CorpusManifestPath, fun(CM) ->
        case {CorpusWant, RawWant} of
            {W, _} when is_binary(W), W =/= <<>> ->
                %% OTP 29 pinned-build quirk family: bound variables used as
                %% case patterns misbehave (see rc_get comment above) - compare
                %% explicitly instead.
                Got = rc_sha_hex(CM),
                case Got =:= W of
                    true -> rc_sha_hex2(RawBin, RawWant);
                    false -> {fail, "corpus MANIFEST sha " ++ Got ++ " /= " ++ W}
                end;
            _ -> {fail, "manifest sha fields absent"}
        end
    end, fun(R) -> {fail, "corpus manifest read: " ++ R} end).

rc_sha_hex2(RawBin, Want) when is_binary(Want), Want =/= <<>> ->
    Got = rc_sha_hex(RawBin),
    case Got =:= Want of
        true -> ok;
        false -> {fail, "arm-b-raw sha " ++ Got ++ " /= " ++ Want}
    end;
rc_sha_hex2(_, _) -> ok.  %% absent artefact pin -> corpus pin alone stands

rc_focus_replay(Repo, RawBin) ->
    Surfaces = [<<"agent-core">>, <<"tools">>],
    Items = lists:append([rc_load_surface(filename:join(Repo, "corpus/items/" ++ binary_to_list(S) ++ ".json"))
                          || S <- Surfaces]),
    Rows = rc_load_rows(RawBin),
    Delta = [{<<"EHCB-r1-AC-05">>, 1},
             {<<"EHCB-r1-AC-06">>, 0}, {<<"EHCB-r1-AC-06">>, 1}, {<<"EHCB-r1-AC-06">>, 2},
             {<<"EHCB-r1-AC-08">>, 0}, {<<"EHCB-r1-AC-08">>, 1}, {<<"EHCB-r1-AC-08">>, 2},
             {<<"EHCB-r1-TL-04">>, 0}, {<<"EHCB-r1-TL-04">>, 1}, {<<"EHCB-r1-TL-04">>, 2},
             {<<"EHCB-r1-TL-06">>, 1}, {<<"EHCB-r1-TL-06">>, 2}],
    Shared = [{<<"EHCB-r1-TL-06">>, 0}],
    St = {[], [], [], [], 0},  %% {delta_bad, regressions, semantic_changed, missing, flips}
    {D1, R1, S1, M1, F1} =
        lists:foldl(fun({ItemId, Prompt, Grader}, {D, Rg, Sc, M, Fl}) ->
            lists:foldl(fun(RI, {D2, Rg2, Sc2, M2, Fl2}) ->
                case rc_find_row(Rows, ItemId, RI) of
                    {ok, Content} ->
                        RawG = rc_grade(Grader, Content),
                        {New, _Class, Applied} = ehr_response_contract:comply(Content, [usr(Prompt)]),
                        NewG = rc_grade(Grader, New),
                        D3 = case {lists:member({ItemId, RI}, Delta), RawG, NewG} of
                                 {true, fail, pass} -> D2;
                                 {true, _, _} -> [{ItemId, RI, {RawG, NewG}} | D2];
                                 {false, _, _} -> D2
                             end,
                        Rg4 = case {RawG, NewG} of
                                  {pass, fail} -> [{ItemId, RI} | Rg2];
                                  _ -> Rg2
                              end,
                        Sc3 = case {rc_grader_type(Grader), Applied} of
                                  {<<"semantic">>, true} -> [{ItemId, RI} | Sc2];
                                  _ -> Sc2
                              end,
                        Fl3 = case {RawG, NewG} of
                                  {fail, pass} -> Fl2 + 1;
                                  _ -> Fl2
                              end,
                        {D3, Rg4, Sc3, M2, Fl3};
                    error ->
                        {D2, Rg2, Sc2, [{ItemId, RI} | M2], Fl2}
                end
            end, {D, Rg, Sc, M, Fl}, lists:seq(0, 2))
        end, St, Items),
    SharedCheck = lists:foldl(fun({ItemId, RI}, Acc) ->
        case rc_find_row(Rows, ItemId, RI) of
            {ok, Content} ->
                RawG = rc_grade(rc_grader_of(ItemId, Repo), Content),
                {New, _, _} = ehr_response_contract:comply(Content, [usr(rc_prompt_of(ItemId, Repo))]),
                NewG = rc_grade(rc_grader_of(ItemId, Repo), New),
                case {RawG, NewG} of
                    {fail, pass} -> Acc;
                    Other -> {[{ItemId, RI, Other} | Acc]}
                end;
            error -> [{ItemId, RI, missing} | Acc]
        end
    end, [], Shared),
    Fail = D1 ++ SharedCheck ++ R1 ++ S1 ++ M1,
    case Fail of
        [] when F1 >= 13 ->
            io:format("  rc_replay: flips=~p delta+shared all flipped, no regressions, semantic untouched~n", [F1]),
            ok;
        [] -> {fail, "flips=" ++ integer_to_list(F1) ++ " < 13"};
        _ -> {fail, "violations: " ++ fmt(Fail) ++ " flips=" ++ integer_to_list(F1)}
    end.

%% helpers ------------------------------------------------------------------

rc_load_surface(Path) ->
    case file:read_file(Path) of
        {ok, Bin} ->
            case ehr_json:decode(Bin) of
                {ok, J} -> rc_items(J);
                {error, R} -> error({surface_decode, Path, R})
            end;
        {error, R} -> error({surface_read, Path, R})
    end.

rc_items(J) when is_list(J) -> rc_item_list(J);
rc_items(J) when is_map(J) -> rc_item_list(rc_get(J, [<<"items">>]));
rc_items(_) -> error(surface_shape).

rc_item_list(List) ->
    [{rc_get(I, [<<"item_id">>]), rc_get(I, [<<"prompt">>]), rc_get(I, [<<"grader">>])}
     || I <- List, is_map(I), is_binary(rc_get(I, [<<"item_id">>]))].

rc_load_rows(Bin) ->
    [rc_row(L) || L <- binary:split(Bin, <<"\n">>, [global]), byte_size(L) > 1,
                  try ehr_json:decode(L) of {ok, _} -> true; _ -> false
                  catch _:_ -> false
                  end].

rc_row(L) ->
    {ok, M} = ehr_json:decode(L),
    {rc_get(M, [<<"item_id">>]), rc_get(M, [<<"repeat_index">>]), rc_get(M, [<<"content">>], <<>>)}.

rc_find_row(Rows, ItemId, RI) ->
    case [{C} || {I, R, C} <- Rows, I =:= ItemId, R =:= RI] of
        [{C}] -> {ok, C};
        _ -> error
    end.

rc_grader_of(ItemId, Repo) ->
    Surfaces = [<<"agent-core">>, <<"tools">>],
    Items = lists:append([rc_load_surface(filename:join(Repo, "corpus/items/" ++ binary_to_list(S) ++ ".json"))
                          || S <- Surfaces]),
    case [{G} || {I, _P, G} <- Items, I =:= ItemId] of
        [{G}] -> G;
        _ -> #{}
    end.

rc_prompt_of(ItemId, Repo) ->
    Surfaces = [<<"agent-core">>, <<"tools">>],
    Items = lists:append([rc_load_surface(filename:join(Repo, "corpus/items/" ++ binary_to_list(S) ++ ".json"))
                          || S <- Surfaces]),
    case [{P} || {I, P, _G} <- Items, I =:= ItemId] of
        [{P}] -> P;
        _ -> <<>>
    end.

rc_grader_type(Grader) -> rc_get(Grader, [<<"type">>], <<>>).

%% strict mirror of campaign_lib.py grade() (digest 71c6efba), focus surfaces
%% only. semantic rows are not graded here (byte-unchanged asserted instead);
%% regex grader unused on focus surfaces but mirrored for completeness.
rc_grade(Grader, Content) ->
    case {rc_grader_type(Grader), rc_get(Grader, [<<"expected">>])} of
        {<<"semantic">>, _} -> skip;
        {<<"exact_match">>, Exp} ->
            case string:trim(rc_bin(Exp)) of
                V -> case string:trim(Content) of V -> pass; _ -> fail end
            end;
        {<<"set_eq">>, Exp} ->
            case rc_set_eq(Content, Exp) of
                pass -> pass; fail -> fail
            end;
        {<<"contains">>, Exp} ->
            case binary:match(Content, rc_bin(Exp)) of
                nomatch -> fail; _ -> pass
            end;
        {<<"int_eq">>, Exp} when is_integer(Exp) ->
            case re:run(Content, <<"-?[0-9]+">>, [{capture, first}]) of
                {match, [{S, L}]} ->
                    try binary_to_integer(binary:part(Content, S, L)) of
                        V when V =:= Exp -> pass; _ -> fail
                    catch error:badarg -> fail
                    end;
                nomatch -> fail
            end;
        {<<"regex">>, Pat} when is_binary(Pat) ->
            try re:run(Content, Pat) of
                {match, _} -> pass; nomatch -> fail
            catch error:_ -> fail
            end;
        _ -> fail
    end.

rc_set_eq(Content, Exp) ->
    Want = rc_set_parse(Exp),
    case rc_set_parse(Content) of
        Want -> pass;
        _ -> fail
    end.

%% campaign_lib._set_eq_parse mirror: list -> sorted stripped elements;
%% content starting with '[' -> inner bracket-split comma-split strip quotes;
%% else comma-split non-empty strip.
rc_set_parse(V) when is_list(V) ->
    lists:sort([string:trim(rc_bin(E)) || E <- V]);
rc_set_parse(C) when is_binary(C) ->
    S = string:trim(C),
    case starts_with_bin(S, <<"[">>) of
        true when byte_size(S) >= 2 ->
            Inner = binary:part(S, 1, byte_size(S) - 2),
            Parts = binary:split(Inner, <<",">>, [global]),
            lists:sort([strip_quotes(string:trim(P)) || P <- Parts]);
        true ->
            Parts = binary:split(S, <<",">>, [global]),
            lists:sort([string:trim(P) || P <- Parts, string:trim(P) =/= <<>>]);
        false -> []
    end;
rc_set_parse(V) -> rc_set_parse(rc_bin(V)).

strip_quotes(B) -> string:trim(string:trim(B, both, "\""), both, "'").

starts_with_bin(B, P) -> binary:part(B, 0, min(byte_size(B), byte_size(P))) =:= P.

rc_bin(V) when is_binary(V) -> V;
rc_bin(V) when is_integer(V) -> integer_to_binary(V);
rc_bin(V) when is_list(V) ->
    try list_to_binary(V) of
        B when is_binary(B) -> B
    catch _:_ -> list_to_binary(lists:flatten(io_lib:format("~p", [V])))
    end;
rc_bin(V) -> list_to_binary(io_lib:format("~p", [V])).

rc_sha_hex(Bin) ->
    D = crypto:hash(sha256, Bin),
    %% lists:flatten of rc_hexd integer codes is a STRING (list of code
    %% points) - the manifest pins are binaries; list =:= binary is false
    %% while ~p renders both identically. Coerce explicitly.
    list_to_binary(lists:flatten([[rc_hexd(C bsr 4), rc_hexd(C band 15)]
                                   || <<C>> <= D])).

rc_hexd(N) when N < 10 -> $0 + N;
rc_hexd(N) -> $a + N - 10.

rc_get(M, K) -> rc_get(M, K, undefined).

%% OTP 29 (pinned build) compiler quirk, measured 2027-01-01: a clause whose
%% pattern is structurally identical to an earlier same-arity clause errors
%% "function X/N already defined" when the module also defines another arity
%% of X (guarded-then-catchall passes in single-arity modules only). Hence
%% single-clause rc_get/3 with the map check inside, and non-identical
%% rc_get1/3 clause patterns.
rc_get(M, K, D) ->
    case M of
        M2 when is_map(M2) -> rc_get1(M2, K, D);
        _ -> D
    end.

rc_get1(M, [], _D) -> M;
rc_get1(M, [K | T], D) ->
    case M of
        #{K := Sub} -> rc_get1(Sub, T, D);
        _ -> D
    end.

rc_artefact_sha(Artefacts, Name) when is_map(Artefacts) ->
    case maps:get(Name, Artefacts, undefined) of
        S when is_binary(S) -> S;
        _ -> <<>>
    end;
rc_artefact_sha(_, _) -> <<>>.

expect_classify(Msgs, Want) ->
    case ehr_response_contract:classify(Msgs) of
        Want -> ok;
        Got -> {fail, "classify " ++ fmt(Got) ++ " /= " ++ fmt(Want)}
    end.

expect_extract(Content, Msgs, WantNew) ->
    case ehr_response_contract:comply(Content, Msgs) of
        {New, _Class, true} when New =:= WantNew -> ok;
        {New, Class, Applied} -> {fail, "comply " ++ fmt({New, Class, Applied}) ++ " /= " ++ fmt(WantNew)};
        Other -> {fail, "comply " ++ fmt(Other)}
    end.

expect_unchanged(Content, Msgs) ->
    case ehr_response_contract:comply(Content, Msgs) of
        {Content, _Class, false} -> ok;
        Other -> {fail, "expected unchanged, got " ++ fmt(Other)}
    end.

usr(P) -> #{<<"role">> => <<"user">>, <<"content">> => P}.

array_prompt() ->
    <<"Using the estate service map: return the two endpoint ids consumed by con/hermes-web-research as a sorted JSON array of strings.">>.

bare_prompt() ->
    <<"What does the storage design say is the ack rule? Answer with the bare rule only, nothing else.">>.

semantic_prompt() ->
    <<"Explain why the corpus is frozen before the battery runs.">>.

with_file(Path, Fun, Err) ->
    case file:read_file(Path) of
        {ok, Bin} -> Fun(Bin);
        {error, R} -> Err(R)
    end.