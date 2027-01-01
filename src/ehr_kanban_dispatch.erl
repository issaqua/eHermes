%% CHG-2026-1217-02 fold (ADR-0007 M8): dispatch-side respawn guard.
%% infrastructure_cooldown spacing between exempt requeues; the guard is
%% extended to crashed runs (upstream V5: cooldown observable post-requeue).
%% Spawn-refusal precedent #114720 semantics — no new accounting path.
-module(ehr_kanban_dispatch).

-include("ehermes.hrl").

-export([respawn_guard/1, requeue/1]).

-spec respawn_guard(binary()) -> ok | {defer, pos_integer()}.
respawn_guard(CardId) ->
    Cooldown = ehr_kanban_config:cooldown_ms(),
    case latest_run(CardId) of
        #kanban_run{outcome = Outcome, infrastructure = true,
                     ended_ms = EndedMs}
          when Outcome =:= crashed; Outcome =:= spawn_failed ->
            Now = os:system_time(milli_seconds),
            case is_integer(EndedMs) andalso Cooldown > 0
                 andalso Now - EndedMs < Cooldown of
                true -> {defer, Cooldown - (Now - EndedMs)};
                false -> ok
            end;
        _ ->
            ok
    end.

-spec requeue(binary()) -> ok | {defer, pos_integer()}.
requeue(CardId) ->
    respawn_guard(CardId).

%% ---- internals ----------------------------------------------------------

-spec latest_run(binary()) -> tuple() | none.
latest_run(CardId) ->
    Runs = [R || {_K, R} <- safe_scan(kanban_runs),
                 element(1, R) =:= kanban_run,
                 R#kanban_run.card_id =:= CardId],
    case lists:sort(fun(A, B) ->
                         started_key(A) >= started_key(B)
                     end, Runs) of
        [Latest | _] -> Latest;
        [] -> none
    end.

-spec started_key(#kanban_run{}) -> integer().
started_key(R) ->
    case R#kanban_run.started_ms of
        N when is_integer(N) -> N;
        _ -> 0
    end.

-spec safe_scan(atom()) -> [{term(), term()}].
safe_scan(Table) ->
    %% Defensive: dispatch must never raise into the requeue path.
    try ehermes_store:scan(Table) of
        L -> L
    catch
        _:_ -> []
    end.