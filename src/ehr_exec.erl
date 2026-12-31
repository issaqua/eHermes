-module(ehr_exec).

%% Campaign-facing execution facade (A|B protocol S4/S6): runs one
%% corpus-shaped item through the gateway ingress and returns a ledger-view
%% map - join keys passed through, measured execution fields (tokens
%% raw/prefill/reused, completion, ttft_s, wall_s, outcome) populated from
%% the session-worker metrics. The ledger row itself (hash chain, arm pins,
%% protocol digest) is the campaign runner's job (protocol S7: durability =
%% Git mirror); this module emits the measurable half.

-export([run_item/1, run_item/2]).

-spec run_item(map()) -> {ok, map()} | {error, term()}.
run_item(Item) ->
    run_item(Item, #{}).

-spec run_item(map(), map()) -> {ok, map()} | {error, term()}.
run_item(Item, Opts) when is_map(Item), is_map(Opts) ->
    Profile = bin(maps:get(profile, Opts, <<"default">>)),
    Envelope = envelope(Item, Opts),
    Timeout = maps:get(timeout_ms, Opts, 180000),
    T0 = erlang:monotonic_time(milli_seconds),
    case ehr_gateway:ingest(Profile, Envelope, #{timeout_ms => Timeout}) of
        {ok, Result} ->
            ExecMs = erlang:monotonic_time(milli_seconds) - T0,
            {ok, ledger_view(Result, Item, Opts, ExecMs)};
        {error, R} ->
            {error, R}
    end;
run_item(_, _) ->
    {error, bad_args}.

envelope(Item, Opts) ->
    Base = #{},
    Base1 = case maps:get(messages, Item, undefined) of
                Ms when is_list(Ms), Ms =/= [] ->
                    Base#{messages => Ms};
                _ ->
                    case maps:get(prompt, Item, undefined) of
                        P when is_binary(P) -> Base#{prompt => P};
                        _ -> Base
                    end
            end,
    Base2 = add(model, maps:get(model, Opts, maps:get(model, Item, undefined)),
                Base1),
    Base3 = add(session_id,
                maps:get(session_id, Opts,
                         default_session_id(Item)),
                Base2),
    add(channel, maps:get(channel, Opts, maps:get(channel, Item, undefined)),
        Base3).

default_session_id(Item) ->
    case maps:get(corpus_item_id, Item, undefined) of
        C when is_binary(C), byte_size(C) > 0 -> <<"exec-", C/binary>>;
        _ -> undefined
    end.

add(_K, undefined, M) -> M;
add(_K, null, M) -> M;
add(K, V, M) -> M#{K => V}.

ledger_view(Result, Item, Opts, ExecMs) ->
    M = maps:get(metrics, Result, #{}),
    WallMs = maps:get(wall_ms, M, ExecMs),
    #{schema_version => 1,
      campaign_id => passthrough(campaign_id, Item, Opts),
      run_id => passthrough(run_id, Item, Opts),
      arm => passthrough(arm, Item, Opts, <<"B">>),
      corpus_item_id => passthrough(corpus_item_id, Item, Opts),
      repeat_index => passthrough(repeat_index, Item, Opts),
      consumer_label => passthrough(consumer_label, Item, Opts),
      task_class => passthrough(task_class, Item, Opts),
      act_id => passthrough(act_id, Item, Opts),
      admission_decision => passthrough(admission_decision, Item, Opts,
                                        admit),
      admission_reason => passthrough(admission_reason, Item, Opts,
                                      <<"exec-path-v1">>),
      engine_slot => passthrough(engine_slot, Item, Opts,
                                 maps:get(engine_slot, M, <<"unset">>)),
      queue_depth_at_admission => passthrough(queue_depth_at_admission,
                                              Item, Opts, 0),
      prompt_tokens_raw => maps:get(prompt_tokens_raw, M, undefined),
      prompt_tokens_prefill => maps:get(prompt_tokens_prefill, M, undefined),
      prompt_tokens_cache_reused =>
          maps:get(prompt_tokens_cache_reused, M, undefined),
      completion_tokens => maps:get(completion_tokens, M, undefined),
      ttft_s => maps:get(ttft_s, M, undefined),
      wall_s => case WallMs of
                    undefined -> undefined;
                    W -> W / 1000.0
                end,
      exec_wall_ms => ExecMs,
      outcome => success,
      model_pin => maps:get(model_pin, M, undefined),
      streamed => maps:get(streamed, M, undefined),
      usage_reported => maps:get(usage_reported, M, undefined),
      content => maps:get(content, Result, <<>>),
      ingress => maps:get(ingress, Result, #{})}.

passthrough(K, Item, Opts) ->
    passthrough(K, Item, Opts, undefined).

passthrough(K, Item, Opts, Default) ->
    case maps:get(K, Opts, undefined) of
        undefined ->
            case maps:get(K, Item, undefined) of
                undefined -> Default;
                V -> V
            end;
        V ->
            V
    end.

bin(undefined) -> <<>>;
bin(B) when is_binary(B) -> B;
bin(L) when is_list(L) -> list_to_binary(L);
bin(A) when is_atom(A) -> atom_to_binary(A, utf8).