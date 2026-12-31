# ADR-0003: Module/behaviour map from hermes-agent v1.1.2 — six Erlang behaviours carry the conversion

- **Status:** Accepted (2026-12-31)
- **Deciders:** solution-architect@cell/foundation-services (Keystone), kanban t_17358e25
- **Baseline:** ADR-0001 pin (d8778557d325ba4ad5c7da02ec9717c7e7b72e66). Full capability inventory with per-row citations: `docs/architecture/ehermes-architecture-2026-12-31.md`.

## Context

Upstream v1.1.2 organises capability as Python packages with import-time registration: tool registry (`tools/registry.py`, `tools/schemas.py`), provider plugins (`providers/base.py`, `plugins/model-providers/<name>/` — lazy `register_provider(ProviderProfile(...))`, last-writer-wins), platform adapters as plugins (`gateway/platforms/base.py` + `plugins/platforms/<name>/adapter.py`), memory-provider ABC (`agent/memory_provider.py`), plugin manager with hooks (`hermes_cli/plugins.py`, `VALID_HOOKS`, `ctx.register_tool`), cron jobs (`cron/jobs.py`), persistence Protocol repos (`persistence/core/`). An Erlang conversion needs named extension points (behaviours) so the build leg implements against contracts and the acceptance leg can derive checks per behaviour — not per Python module.

## Decision

Six behaviours define every extension point in eHermes v1. Typespec-gated (Dialyzer is a build gate). Mapping summary — full table with dropped/changed/deferred rows in the design doc:

| Behaviour | Replaces (upstream, at pin) | Supervision |
|---|---|---|
| `ehermes_tool` — `schema/0`, `execute/2`, `check/0` | `tools/registry.py` + `tools/*.py` handlers (JSON-string returns → typed Erlang terms); `check/0` replaces the TTL-cached `check_fn` | registry gen_server under `ehr_tool_sup`; invocations temporary |
| `ehermes_channel` — `connect/1`, `handle_in/2`, `send/2` | `gateway/platforms/base.py` + `plugins/platforms/*` (21 adapters upstream) | dynamic children of `ehr_gateway_sup`, one_for_one each |
| `ehermes_model` — `chat/2` (streaming) | `providers/base.py` + `plugins/model-providers/*`; wire contract = OpenAI-completions with non-empty content (service-map `con/hermes-main-path`) | pools under `ehr_model_sup` |
| `ehermes_store` — read/write/claim/health | `persistence/core/` Protocol repos + `persistence/sqlite/` → **Mnesia**, fail-closed (ADR-0006) | `ehr_mnesia_sup` |
| `ehermes_job` — `run/1`, `schedule/0` | `cron/jobs.py` + `cron/scheduler.py` tick loop; ONE scheduler process invariant (`cron/scheduler_thread.py`) | `ehr_cron_sup` |
| `ehermes_plugin` — `register/1` (Erlang module, catalog YAML with sha pins) | `hermes_cli/plugins.py` PluginManager; **Python plugins do not port** (ADR-0004 escalation) | catalog-validated at boot; unknown kind = boot refusal |

Non-behaviour conversions: turn loop `agent/conversation_loop.py` + `agent/turn_*.py` → session gen_server state machine (phases: preflight, api_call, tool_round, final_response, stop_gates — one per function group, immutable context per ADR-0002 rule 4); prompt assembly `agent/prompt_builder.py` → pure module (byte-stable system prompt invariant kept); compression `agent/compaction/` → pure module, sole context-mutation path; aux LLM lanes `agent/auxiliary_client.py` → `ehermes_model` calls routed by lane tag (compression, title, memory_rewrite, goal_judge, tts_tags, monitor — service-map `con/hermes-aux-routing`); kanban `hermes_cli/kanban.py` → board store on `ehermes_store` + dispatcher loop; approval gate `approval/gate.py` + secret scoping `agent/secret_scope.py` → fail-closed Erlang modules (secret scope = process message envelope, never globals).

## Options considered

1. **One behaviour per upstream package (1:1 port).** Rejected: preserves Python module boundaries that carry no Erlang value; six behaviours cover every extension point with room for the acceptance suite to derive one check family per behaviour.
2. **No behaviours — plain modules with callbacks by convention.** Rejected: untyped extension points fail the Dialyzer gate and give the acceptance leg nothing to pin.
3. **Macro-based plugin dispatch (upstream `VALID_HOOKS` style).** Rejected: hook soup is the upstream's own cited debt; behaviours are compile-time checked.

## Consequences

- Build leg implements the six behaviours + the session state machine; every implemented module names its behaviour in `docs/architecture` parity-map row.
- Acceptance leg derives checks per behaviour row (incl. "no seventh extension point without an ADR").
- Dropped/deferred rows (web dashboard, legacy `hermes_state.py`, Desktop/Electron, TUI renderer, ACP, batch runner, speech local engines) are listed in the design doc with reasons; deferral is a design-doc row, not a silent omission.