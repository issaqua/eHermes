# eHermes architecture — conversion of hermes-agent v1.1.2 to pure Erlang/OTP

**BLUF:** eHermes is a behaviour-preserving Erlang/OTP conversion of NousResearch/hermes-agent at the ratified pin (ADR-0001: tag `v1.1.2`, commit `d8778557d325ba4ad5c7da02ec9717c7e7b72e66`), serving the full estate parity surface ruled by the principal on 2026-12-31 ("We want gateway, channels tools cron and kanban" / "Everything we are using today, we want to be able to use in the eHermes"). Six Erlang behaviours carry every extension point (ADR-0003); one OTP application with a root one_for_one tree (ADR-0002); zero Python in the tree, enforced by pipeline gate, with the Python-plugin ecosystem escalated not smuggled (ADR-0004); SCS-0 r11 binds now, DCS r1 binds forward with per-module unratified markers (ADR-0005); storage and acceptance legs build against the ADR-0006 contract.

**Stamp:** solution-architect@cell/foundation-services (Keystone) — routing row `solution-design`, per-cell, status proposed (business-process/org-routing/persona-scope-routing.yaml); cell inferred from wl/int/hermes ownership (foundation-services-director). Task: kanban t_17358e25. Date: 2026-12-31.

**Verification seam (D-058):** this design doc + ADR set hand to an independent verifier; the build leg (t_c9fe8ef1) and the acceptance leg (t_fdf417fb, quality-engineer) are separate seats. The conformance test, not this document, is the deliverable.

---

## 1. Context (C4 level 1)

```
            ┌──────────────────────────────────────────────────────┐
 clients ──▶│                        eHermes                        │──▶ model endpoints
 (CLI/TUI/  │   pure Erlang/OTP app (ADR-0002 tree)                  │    (basalt.int:8080,
  channels) │   gateway · channels · tools · cron · kanban · agent   │     router.inpod:18434,
            │            │                      │                    │     llamacpp-router)
            └────────────┼──────────────────────┼────────────────────┘
                         ▼                      ▼
                  Mnesia cluster          external processes (wire only)
                  (ehermes_store,         MCP servers · browser-harness/CDP ·
                   fail-closed,          arr APIs · comfyui · firecrawl/searxng ·
                   ADR-0006)             telegram-notify · kubectl (RBAC SA)
```

A non-technical reader: eHermes is the estate's agent platform rewritten in Erlang so the whole surface the estate uses today — gateway, channels, tools, cron, kanban — runs under one supervised, type-checked, Python-free tree, with Mnesia as the database.

## 2. Parity scope — enumerated from the estate service map

Source: `business-process/ops/service-map/map.yaml`, hermes_agent repo commit `e7efdffb8ba544201773c3b348f976ccec8d3495`, file sha256 `b22db383dba5af300c3987467dfaa2b80c35d110766e6fb2211d7b3b7a42331e`, consumers register (lines 1049–1143). "Today" is measured from the map, not remembered.

| Consumer row (map id) | Estate consumption today | eHermes carrier |
|---|---|---|
| `con/hermes-main-path` | gateway main-path inference, all personas → `ep/basalt.int:8080`, OpenAI-completions contract w/ non-empty content (R-012 caveat) | `ehermes_model` + gateway session path |
| `con/hermes-aux-routing` | aux lanes: compression, title_generation, memory_query_rewrite, goal_judge, tts_audio_tags, monitor → `ep/router.inpod:18434` | aux lane tags on `ehermes_model` calls |
| `con/hermes-decision-model` | decision/router tier → `eng/llamacpp-router` (single-model regime D-138) | model registry config |
| `con/hermes-web-research` | web research / browser tools → firecrawl, searxng (internal-first D-068) | `ehermes_tool` web tools + external CDP/browser processes |
| `con/hermes-image-gen` | image/video gen skills → comfyui (idle-evict courtesy) | `ehermes_tool` image_gen → external HTTP |
| `con/hermes-arr-skills` | skills sonarr-batch-import, media-library-sync → arr v3 APIs | skills (data) + `ehermes_tool` HTTP calls |
| `con/agent-rbac-sa` | kubectl in skills, ns-scoped RBAC Rev2/Rev3 + deltas | terminal tool + kubectl external process; RBAC unchanged (k8s-side) |
| `con/telegram-notify` | approval + alert notifications → telegram-api | `ehermes_channel` telegram adapter + approval gate |

Principal's named surfaces — **gateway, channels, tools, cron, kanban** — map to upstream areas inventoried in §4 rows G, C, T, K respectively.

## 3. Non-goals (v1)

- Third-party **Python** plugin parity (escalated, ADR-0004 rule 4).
- Desktop/Electron and web dashboard UIs (upstream itself deprecates `web/`; renderers are TS, out of tree — ADR-0004 rule 3).
- ACP editor-adapter server (deferred; wire protocol preserved as JSON-RPC surface).
- Local speech engines as in-tree code (external-process only, row S).
- Any upstream write (estate token read-only on upstream; push scope verified on eHermes only — ADR-0001).

## 4. Capability inventory → OTP mapping

Citations are repo-relative paths at the ADR-0001 pin; every path verified present at that commit on 2026-12-31. Disposition: **convert** (behaviour preserved, language changed), **change** (behaviour deliberately altered), **defer** (post-v1, contract preserved), **drop** (gone, reason given), **escalate** (cannot be expressed without Python — ADR-0004). DCS marker per ADR-0005 rule 2: all `src/` modules are DCS-R1-UNRATIFIED pending council (org:A-2130, due 2027-01-02).

### A. Agent loop / session
| Upstream | Disposition | eHermes target |
|---|---|---|
| `run_agent.py` (AIAgent facade), `agent/turn_facade.py`, `agent/turn_facade_lease.py` | convert | session gen_server lifetime = turn lease (ADR-0002 rule 2) |
| `agent/conversation_loop.py::run_conversation`; phases `agent/turn_preflight.py`, `turn_api_call.py`, `turn_tool_round.py`, `turn_final_response.py`, `turn_stop_gates.py`, `turn_truncation.py`, `turn_recovery.py`; `agent/iteration_budget.py` | convert | session state machine, one phase group per module group; budget = process state, not globals |
| `agent/agent_init*.py` (fallback, compression notice, memory provider, ollama, params, plugin deps, session) | convert | session init function group; profile scope in message envelope |
| `agent/subagents/` (`batch.py`, `background.py`, `child_run.py`, `continuation.py`) | convert | dynamic child sessions under `ehr_session_sup`; background = temporary children (upstream: process-local only, cron/AGENTS.md) |
| `batch_runner.py` (multiprocessing Pool, JSONL checkpoints, --resume) | change | OTP parallel task supervision over `ehr_session_sup`; checkpoint rows on `ehermes_store` |
| `agent/activity_tracking.py`, `agent/account_usage*.py` | convert | telemetry rows via store; usage cache = ETS |

### B. Tool dispatch
| Upstream | Disposition | eHermes target |
|---|---|---|
| `tools/registry.py` (`register()`, `handle_function_call()`, TTL-cached `check_fn`), `tools/schemas.py` (`discover_builtin_tools()`) | change | `ehermes_tool` behaviour; `check/0` replaces TTL cache; discovery = compile-time module list + catalog, not import scan |
| `tools/*.py` handlers (terminal_tool, delegate_task_tool, cronjob_tools, kanban_tools, code_execution_tool, computer_use_tool, image_generation_tool, skill_usage, skills_hub_official, browser_cdp_tool, browser_dialog_tool, browser_vault_tool, annotate_preview_tool, …) | convert | one Erlang module per tool implementing `ehermes_tool`; typed terms replace JSON-string returns |
| `tools/toolsets.py`, `toolset_distributions.py` | convert | toolset = named module lists in config |
| `tools/mcp/manager.py` (MCP client) | convert | MCP client process; servers are external (ADR-0004 rule 2) |
| `tools/connectors/` | convert | connector modules behind `ehermes_tool` |
| `agent/tool_executor.py`, `agent/inline_tool_executors.py` (inline todo_list/memory) | convert | inline executors = session-process-internal calls, same intercept point |
| `agent/secret_scope.py::get_secret` (fail-closed `UnscopedSecretError`) | convert | fail-closed secret fetch from scope envelope; unsourced = error, never default (port of HX002 leak class out) |

### C. Gateway / channels
| Upstream | Disposition | eHermes target |
|---|---|---|
| `gateway/run.py` (asyncio loop + thread-pool executor), `gateway/run_busy.py`, `gateway/session_controls.py`, `gateway/authz_mixin.py`, `gateway/status.py` (`gateway_state.json` stamp) | convert | `ehr_gateway_sup`; busy routing = router process; status stamp = store row + health cache |
| `gateway/platforms/base.py`, `api_server.py`, `webhook_ingress.py`, `shared_ingress.py`, `event.py` | convert | `ehermes_channel` behaviour + HTTP ingress (ranch) |
| `plugins/platforms/*` — 21 adapters (a2a, bluebubbles, buzz, discord, email, google_chat, irc, line, matrix, mattermost, ntfy, photon, raft, signal, simplex, slack, sms, teams, telegram, whatsapp, whatsapp_cloud) | change | v1 ships the estate-consumed set first: **telegram** (con/telegram-notify), plus HTTP/API ingress; remainder = catalog-driven per adapter, one_for_one dynamic children. Streaming contract kept: one cumulative prefix-stable native stream per relayed turn (gateway/AGENTS.md; contract test upstream `tests/gateway/test_stream_final_contract.py`) |
| `gateway/slash_commands_*.py`, `hermes_cli/commands.py` (`COMMAND_REGISTRY`, single source CLI/gateway/Telegram/Slack) | convert | one slash registry module serving all surfaces (upstream invariant kept) |
| `gateway/kanban_watchers*.py`, `gateway/cron_fire.py` | convert | watcher processes under kanban/cron subtrees |

### D. Cron / kanban
| Upstream | Disposition | eHermes target |
|---|---|---|
| `cron/scheduler.py` (tick loop), `cron/jobs.py` (`jobs.json`), `cron/jobs_time.py`, `cron/missed_runs.py` (catch-up) | convert | `ehermes_job` behaviour; job store on `ehermes_store` (jobs table), not JSON file |
| `cron/scheduler_thread.py::SupervisedTickerThread` — ONE supervised thread iterating profiles sequentially, never N; `cron/scheduler_gateway_gate.py` (headless ticks refuse, never spawn); per-home tick lock `<home>/cron/.tick.lock`; idle watchdog | convert | ONE scheduler process, sequential profile iteration (invariant ported verbatim); tick lock = store claim row (claims table, ADR-0006 rule 4); gateway gate = refusal message |
| `cron/worker_bootstrap.py` (subprocess workers, pinned PYTHONPATH) | change | workers = supervised ephemeral processes; no PYTHONPATH concept |
| `hermes_cli/kanban.py` + `kanban_db*` siblings, `tools/kanban_tools.py`, dispatcher in gateway, workers via `hermes_cli.kanban_worker_client` (allowlisted env) | convert | `ehr_kanban_sup`: board store (`kanban_boards`, `kanban_cards`), dispatcher loop, temporary workers; env allowlist = message-envelope scope |

### E. Prompt / context / compression
| Upstream | Disposition | eHermes target |
|---|---|---|
| `agent/prompt_builder.py` (AGENTS.md context merge git-root→CWD, capped; byte-stable system prompt invariant) | convert | pure module; byte-stability kept as a property test in the acceptance suite |
| `agent/subdirectory_hints.py` (head+tail truncated append) | convert | pure module |
| `agent/compaction/` (`turn/runtime_bridge.py`, `turn/preflight_flow.py`, `conversation_compression_manual.py::compress_now`, `context_compressor` chain, two layers 85%/50%, prune-then-summarize via aux model, `_redact_compaction_text`), root `trajectory_compressor.py` | convert | compression module = sole context-mutation path (ADR-0002 rule 4); redaction kept |
| `agent/i18n.py` + `locales/<lang>.yaml` | convert | i18n = ETS-loaded YAML packs |
| `agent/auxiliary_client.py`, `auxiliary_hooks.py`, `auxiliary_key_rotation.py`, `agent/model_metadata.py` | convert | aux lanes via `ehermes_model` w/ lane tags (con/hermes-aux-routing); key rotation = config server |

### F. Model providers
| Upstream | Disposition | eHermes target |
|---|---|---|
| `providers/base.py`, `providers/model.py`, `providers/plugin_reload.py`; `plugins/model-providers/*` (~37, lazy `register_provider`, last-writer-wins) | change | `ehermes_model` behaviour; registry = catalog-validated Erlang modules; last-writer-wins replaced by boot refusal on duplicate id |
| `agent/anthropic_adapter.py` + `agent/anthropic_*.py`; `api_mode` chat_completions/codex_responses (`run_agent.py`) | convert | wire adapters as `ehermes_model` implementations; OpenAI-completions contract first (con/hermes-main-path) |

### G. Persistence / state
| Upstream | Disposition | eHermes target |
|---|---|---|
| `persistence/core/` (Protocol repos, typed errors, `StoreAdmin`), `persistence/sqlite/` (`_schema_ddl.py`), door `persistence_assembly.py` | change | `ehermes_store` on **Mnesia**, fail-closed + epoch fence (ADR-0006); single-door invariant kept: no Mnesia access outside `ehr_mnesia_sup` |
| `hermes_state.py` (legacy shim, deprecated v1.3.0 upstream) | drop | legacy compat layer; eHermes is greenfield — no plugin shim to serve |
| `session_keys.py`, `session_rescue.py`, `session_retention.py`, `session_rules/` | convert | session lifecycle modules on store tables |
| `hermes_cli/config.py` (`DEFAULT_CONFIG`, `atomic_config_write`), `~/.hermes/config.yaml` + `.env`, `hermes_constants.py::get_hermes_home()` | convert | `ehr_config_sup` gen_server; profile-aware paths = explicit scope arg, never globals (HX001 rule ported) |

### H. CLI / TUI / web surfaces
| Upstream | Disposition | eHermes target |
|---|---|---|
| `cli.py` (`HermesCLI` REPL, `_SLASH_DISPATCH`) + `hermes_cli/cli_*_mixin.py`, `hermes_cli/curses_ui.py`, `skin_engine.py` (pure YAML) | convert | escript/release CLI sharing the slash registry; skins stay data |
| `hermes_cli/gateway.py`, `gateway_runtime_attach.py`, `profiles.py` (multiplexed serving) | convert | one node serves many profiles (upstream rule kept); profile = scope tag |
| `tui_gateway/` (JSON-RPC ws/stdio, `contracts/` Pydantic→TS) + `ui-tui/` (Ink renderer) | defer | wire contract re-declared as Erlang typespecs (ADR-0004 rule 3); renderer out of tree, post-v1 |
| `hermes_cli/web_server.py` + `web_routers/*`, `web/src/` (deprecated dashboard), `hermes_cli/pty_bridge.py` | drop | upstream deprecates `web/` (web/AGENTS.md); PTY bridge is POSIX-python-specific; desktop owns new UI upstream — not ported |
| `apps/desktop/` (Electron), `apps/shared/` (TS client, generated contracts), `apps/docs/` | defer | renderers/docs are TS, external clients; post-v1 |

### I. Skills / plugins / memory
| Upstream | Disposition | eHermes target |
|---|---|---|
| `skills/<category>/`, `optional-skills/` (SKILL.md frontmatter), `tools/skills_hub_official.py`, `tools/skill_usage.py` | convert | skills = data + index; usage rows on store; authoring standards re-expressed Erlang-side (ADR-0004 rule 5) |
| `agent/curator.py`, `curator_backup.py` (tar.gz snapshot), `hermes_cli/curator.py`; `agent/skill_commands.py` (inject as user message, never system prompt) | convert | curator process; injection point kept (security-relevant invariant) |
| `hermes_cli/plugins.py` (PluginManager, `VALID_HOOKS`, `ctx.register_tool`…), `hermes_sdk/` (Python-only SDK), `plugin-catalog/*.yaml` (40-hex sha pins, `removed.yaml`), `plugins/plugin_loader.py` | escalate | **ADR-0004 rule 4:** Python plugin form does not port; `ehermes_plugin` = Erlang-module form + catalog sha-pin admission; third-party Python plugins = change request to principal |
| `agent/memory_manager.py`, `agent/memory_provider.py` (ABC, `spawn_context_thread` contextvars), `plugins/memory/` (bundled-first discovery chain) | change | memory = `ehermes_tool` + store tables (memory rows); provider ABC → Erlang behaviour; end-of-session extraction kept |

### J. Browser / speech / terminal / platform
| Upstream | Disposition | eHermes target |
|---|---|---|
| `browser/launcher.py`, `session*.py`, `supervisor*.py`, `lightpanda.py`, `session_cloud.py`; `tools/browser_use_cli.py` (CDP via browser-harness) | convert | browser supervisor process; harness = external (CDP over WebSocket); reaper/cache-key rules kept (0700 dirs, one browser per cache key) |
| `speech/synthesis/*`, `speech/transcription/*` (whisper_cpp bindings), `speech/wake_word/*` | change | TTS/STT via external engines (HTTP/port); local C-bindings (whisper_cpp) do not port as in-tree code — external process only |
| `terminal_backends/backends.py` (local, docker, ssh, modal, managed_modal, daytona, vercel_sandbox, plugin), `process_registry*`, `sudo.py` | convert | backend table → module list behind `ehermes_tool` terminal; process registry = supervised port owners |
| `acp_adapter/gateway_server.py` ("never constructs an execution owner") + siblings | defer | ACP projection post-v1; the no-execution-owner invariant recorded for when it lands |
| `hermes_platform/` (`host/facts.py`, `host/runtime.py`, `host/products.py`, `resolver/`; lookup never installs) | convert | platform facts module; same invariant |

### K. Approval / security
| Upstream | Disposition | eHermes target |
|---|---|---|
| `approval/gate.py`, `tool_policy.py`, `threat_patterns.py`, `floors.py`, `yolo.py`, `human_wait.py`, `write_approval.py`, `clarify_gateway.py`, `preapproved.py`, `allowlist_file.py`; `tools/approval*.py` wrappers | convert | approval gate module in the session path; human_wait = channel reply await (telegram per con/telegram-notify) |
| `hermes_cli/auth_nous.py`, `auth_oauth_pkce_plugin.py`, `auth_device_flow.py`, `anon_auth.py` (free tier, /login off-turn paired DM only) | convert | auth modules; off-turn invariant kept |

## 5. Fitness functions (one standard = one seat + one enforcing test)

| Test | Pins | Seat |
|---|---|---|
| no-Python pipeline check (fail build on any `.py`, Python in scripts) | ADR-0004 | build leg authors, acceptance leg re-runs (D-058) |
| behaviour conformance scan (six behaviours; seventh = ADR required) | ADR-0003 | acceptance leg |
| supervision tree shape check | ADR-0002 | acceptance leg |
| fail-closed write refusal + epoch fence demo (measured, replicas < N) | ADR-0006 | storage leg demonstrates, acceptance leg grades |
| byte-stable system prompt property test | §4-E upstream invariant | acceptance leg |
| DCS-R1-UNRATIFIED marker present per module | ADR-0005 | acceptance leg |
| parity map: convert/change rows implemented; escalate rows labelled expected-red | §4 | acceptance leg |

## 6. Risks and escalations

1. **Python plugin ecosystem** — escalated (ADR-0004 rule 4); change request to principal; does not block estate parity (consumers are built-in-tool level, §2).
2. **21 channel adapters at once** — risk of a wide first build; v1 sequence: telegram + HTTP ingress first (estate-consumed), remainder catalog-driven. Recorded here so the build leg does not silently narrow: narrowing is a ruling, not a default.
3. **DCS r1 amendment risk** — council due 2027-01-02; markers force re-check (ADR-0005 rule 2).
4. **Mnesia measured traps** — all seven floor rules live in ADR-0006; storage leg must read skill `erlang-otp29-mnesia-estate` before designing (its card mandates it).
5. **Prompt-cache invariant** — any eHermes feature that mutates past context mid-conversation (other than compression) breaks the cached prefix and multiplies cost (upstream AGENTS.md); structural guard in ADR-0002 rule 4, property test in §5.