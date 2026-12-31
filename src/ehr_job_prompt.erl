-module(ehr_job_prompt).
-behaviour(ehermes_job).

%% Cron surface hook: a generic ehermes_job that executes one prompt per
%% fire via the gateway ingress. The prompt text lives in kv_config at
%% <<"cron/", Name/binary, "/prompt">> (ops wires it; the jobs row carries
%% name/profile/schedule only). schedule/0 is empty by design: cadence is
%% the jobs-table fact set by ehr_cron:add_job/3, not a module constant.

-export([run/1, schedule/0]).

-spec run(ehermes_job:job_spec()) -> ehermes_job:run_result().
run(Spec) when is_map(Spec) ->
    Name = bin(maps:get(name, Spec, <<>>)),
    Profile = bin(maps:get(profile, Spec, <<"default">>)),
    case prompt_for(Name) of
        {ok, Prompt} ->
            case ehr_gateway:ingest(Profile, #{prompt => Prompt}) of
                {ok, _} -> ok;
                {error, R} -> {error, R}
            end;
        error ->
            {error, {no_prompt, Name}}
    end;
run(_) ->
    {error, bad_spec}.

-spec schedule() -> [{binary(), pos_integer()}].
schedule() ->
    [].

prompt_for(Name) when is_binary(Name), byte_size(Name) > 0 ->
    Path = <<"cron/", Name/binary, "/prompt">>,
    try ehermes_store:read(kv_config, Path) of
        {ok, Row} when tuple_size(Row) >= 2, element(1, Row) =:= kv ->
            case element(2, Row) of
                P when is_binary(P), byte_size(P) > 0 -> {ok, P};
                _ -> error
            end;
        _ ->
            error
    catch
        E:C ->
            _ = {E, C},
            error
    end;
prompt_for(_) ->
    error.

bin(undefined) -> <<>>;
bin(B) when is_binary(B) -> B;
bin(L) when is_list(L) -> list_to_binary(L);
bin(A) when is_atom(A) -> atom_to_binary(A, utf8).