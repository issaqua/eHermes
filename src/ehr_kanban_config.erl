%% CHG-2026-1217-02 fold (ADR-0007 M8/M10): dispatch-side config surfaces.
%% Kill-switch env is read at EVERY decision point (no-redeploy property,
%% upstream os.environ parity); cooldown rides app env with the upstream
%% default (DEFAULT_RATE_LIMIT_COOLDOWN_SECONDS = 300 -> 300000 ms).
-module(ehr_kanban_config).

-export([infra_exempt_enabled/0, cooldown_ms/0]).

-define(INFRA_EXEMPT_ENV, "HERMES_KANBAN_INFRA_EXEMPT").
-define(DEFAULT_COOLDOWN_MS, 300000).

-spec infra_exempt_enabled() -> boolean().
infra_exempt_enabled() ->
    %% M10: default enabled; ONLY exact "0" disables (upstream != "0").
    case os:getenv(?INFRA_EXEMPT_ENV) of
        false -> true;
        "0" -> false;
        _ -> true
    end.

-spec cooldown_ms() -> non_neg_integer().
cooldown_ms() ->
    case application:get_env(ehermes, rate_limit_cooldown_ms) of
        {ok, N} when is_integer(N), N >= 0 -> N;
        _ -> ?DEFAULT_COOLDOWN_MS
    end.