# eHermes parity map — r1 (build leg t_c9fe8ef1, 2026-12-31)

Provenance: upstream pin hermes-agent v1.1.2 @ d8778557d325ba4ad5c7da02ec9717c7e7b72e66 (ADR-0001);
service map `business-process/ops/service-map/map.yaml` @ 7e0d57ab793, sha256 b22db383dba5af300c3987467dfaa2b80c35d110766e6fb2211d7b3b7a42331e (consumers register lines 1049-1143);
ADR-0002 (tree), ADR-0003 (behaviours), ADR-0004 (no-Python), ADR-0006 (write path); storage design @ a269897.

DCS status: proposal r1 unratified at build time (principal ruling 2026-12-31 "APPROVED TO PROCEED";
ratification CHG-2026-1231-01 in flight; re-check trigger org:A-2130 due 2027-01-02).
Every module row below carries DCS-R1-UNRATIFIED (ADR-0005 rule 2).

## Surfaces (principal ruling, 2026-12-31: gateway, channels, tools, cron, kanban + full estate surface)

| surface | eHermes modules | disposition | dcs |
|---|---|---|---|
| gateway | ehr_gateway, ehr_gateway_sup | convert (status + channel registry + ingress prompt path; platform wire adapters are change rows) | DCS-R1-UNRATIFIED |
| channels | ehr_gateway (ehermes_channel host), ehermes_channel | convert (channel behaviour + registry; transport adapters over wire) | DCS-R1-UNRATIFIED |
| tools | ehr_tool, ehr_tool_sup, ehermes_tool | convert (registry + dispatch; tool modules are ehermes_tool plugins) | DCS-R1-UNRATIFIED |
| cron | ehr_cron, ehr_cron_sup, ehermes_job, ehr_job_prompt | convert (ONE scheduler process invariant; job modules are ehermes_job plugins; ehr_job_prompt executes kv_config prompts via gateway ingress) | DCS-R1-UNRATIFIED |
| kanban | ehr_kanban, ehr_kanban_sup, ehr_kanban_accounting, ehr_kanban_config, ehr_kanban_dispatch | convert (boards/cards + claims-table assignment; run_prompt card hook over gateway ingress; CHG-2026-1217-02 dispatch-side infra-failure exemption fold per ADR-0007) | DCS-R1-UNRATIFIED |
| sessions | ehr_session_sup (simple_one_for_one, temporary), ehr_session_worker | convert (agent-core prompt path: bounded tool rounds, messages + telemetry rows best-effort) | DCS-R1-UNRATIFIED |
| config | ehr_config, ehr_config_sup | convert (kv_config store-backed) | DCS-R1-UNRATIFIED |
| model | ehr_model, ehr_model_sup, ehermes_model, ehr_provider_http | convert (registry + config-driven chat dispatch to the wire adapter; provider chat over wire, credentials from estate secret store — unconfigured models fail closed not_configured) | DCS-R1-UNRATIFIED |
| skills | ehr_skills, ehr_skills_sup | convert (skill_usage tracking) | DCS-R1-UNRATIFIED |
| health | ehr_health, ehr_health_sup, ehr_divergence | convert (read-only probes, cached snapshot) | DCS-R1-UNRATIFIED |
| storage | ehr_store_txn, ehermes_store, ehr_store_ids, ehr_hex, ehr_json, ehr_mirror_sup, ehr_mirror_worker | convert (fail-closed write path, epoch fence, uuidv7, claims, journal, Git mirror, divergence alarm) | DCS-R1-UNRATIFIED |
| plugins | ehr_plugin_catalog, ehermes_plugin | convert (Erlang-module form + catalog sha pins) | DCS-R1-UNRATIFIED |

## Consumer rows (service-map consumers register — all eight covered)

| consumer | eHermes modules | disposition | dcs |
|---|---|---|---|
| con/hermes-main-path | ehr_session_worker, ehr_model, ehr_gateway, ehr_tool, ehr_provider_http, ehr_exec | convert | DCS-R1-UNRATIFIED |
| con/hermes-aux-routing | ehr_model (auxiliary client surface), ehr_gateway | convert | DCS-R1-UNRATIFIED |
| con/hermes-decision-model | ehr_model | convert | DCS-R1-UNRATIFIED |
| con/hermes-web-research | ehr_tool (web-research tools as ehermes_tool plugins) | convert | DCS-R1-UNRATIFIED |
| con/hermes-image-gen | ehr_tool (image-gen tools as ehermes_tool plugins) | convert | DCS-R1-UNRATIFIED |
| con/hermes-arr-skills | ehr_skills | convert | DCS-R1-UNRATIFIED |
| con/agent-rbac-sa | ehr_kanban (claims), ehr_store_txn (fail-closed writes) | change (RBAC gate re-expressed as claims-table + epoch fence; python approval/gate.py has no in-tree equivalent by design) | DCS-R1-UNRATIFIED |
| con/telegram-notify | ehr_gateway (channel host), ehermes_channel | convert | DCS-R1-UNRATIFIED |

## Module inventory (one row per src module)

| module | role | disposition | dcs |
|---|---|---|---|
| ehermes_app | application behaviour; boot refusal on catalog failure | convert | DCS-R1-UNRATIFIED |
| ehr_root_sup | root supervisor, one_for_one, ten named subtrees | convert | DCS-R1-UNRATIFIED |
| ehr_mnesia_sup | storage subtree supervisor | convert | DCS-R1-UNRATIFIED |
| ehr_store_ids | uuidv7 minter (16-byte, ts-monotonic, counter within ms) | convert | DCS-R1-UNRATIFIED |
| ehr_hex | hex encode/decode for digests and mirror fields | convert | DCS-R1-UNRATIFIED |
| ehr_store_txn | store door: fail-closed writes, epoch fence, claims, journal, sweeps, health | convert | DCS-R1-UNRATIFIED |
| ehr_json | JSON encode/decode with key normalization (mirror lines) | convert | DCS-R1-UNRATIFIED |
| ehermes_store | store behaviour + facade (suite-pinned callback names) | convert | DCS-R1-UNRATIFIED |
| ehr_mirror_sup | mirror subtree supervisor | convert | DCS-R1-UNRATIFIED |
| ehr_mirror_worker | Git-mirror journal serializer (JSONL, hex term fields) | convert | DCS-R1-UNRATIFIED |
| ehr_divergence | divergence poller; refreshes cached health snapshot | convert | DCS-R1-UNRATIFIED |
| ehr_plugin_catalog | boot-time plugin validation (module form + sha pins) | convert | DCS-R1-UNRATIFIED |
| ehermes_tool | tool behaviour (schema/0, execute/2, check/0) | convert | DCS-R1-UNRATIFIED |
| ehermes_channel | channel behaviour (connect/1, handle_in/2, send/2) | convert | DCS-R1-UNRATIFIED |
| ehermes_model | model behaviour (chat/2; OpenAI-completions wire at adapter) | convert | DCS-R1-UNRATIFIED |
| ehermes_job | job behaviour (run/1, schedule/0; ONE scheduler process) | convert | DCS-R1-UNRATIFIED |
| ehermes_plugin | plugin behaviour (register/1) | convert | DCS-R1-UNRATIFIED |
| ehr_config_sup | config subtree supervisor | convert | DCS-R1-UNRATIFIED |
| ehr_config | config worker (kv_config store-backed get/put/list) | convert | DCS-R1-UNRATIFIED |
| ehr_model_sup | model subtree supervisor | convert | DCS-R1-UNRATIFIED |
| ehr_model | model worker (registry; chat/2 dispatches to the configured provider adapter; unconfigured fails closed not_configured) | convert | DCS-R1-UNRATIFIED |
| ehr_provider_http | OpenAI-completions wire adapter (raw gen_tcp HTTP/1.1 + incremental SSE; httpc {stream,true} ignored and recv charlists measured on the pinned build; https fails closed) | convert | DCS-R1-UNRATIFIED |
| ehr_session_sup | session subtree supervisor (simple_one_for_one, temporary children) | convert | DCS-R1-UNRATIFIED |
| ehr_session_worker | session worker (temporary; session death is not app failure; agent-core prompt path with bounded tool rounds) | convert | DCS-R1-UNRATIFIED |
| ehr_tool_sup | tool subtree supervisor | convert | DCS-R1-UNRATIFIED |
| ehr_tool | tool worker (registry + dispatch with callback validation) | convert | DCS-R1-UNRATIFIED |
| ehr_gateway_sup | gateway subtree supervisor | convert | DCS-R1-UNRATIFIED |
| ehr_gateway | gateway worker (status rows + channel registry + ingress prompt path with channel reply hook) | convert | DCS-R1-UNRATIFIED |
| ehr_cron_sup | cron subtree supervisor | convert | DCS-R1-UNRATIFIED |
| ehr_cron | cron worker (ONE scheduler process; ticks jobs table) | convert | DCS-R1-UNRATIFIED |
| ehr_job_prompt | ehermes_job plugin: one prompt per fire from kv_config via gateway ingress | convert | DCS-R1-UNRATIFIED |
| ehr_kanban_sup | kanban subtree supervisor | convert | DCS-R1-UNRATIFIED |
| ehr_kanban | kanban worker (boards/cards; claims-table assignment; run_prompt card hook) | convert | DCS-R1-UNRATIFIED |
| ehr_skills_sup | skills subtree supervisor | convert | DCS-R1-UNRATIFIED |
| ehr_skills | skills worker (skill_usage recording) | convert | DCS-R1-UNRATIFIED |
| ehr_health_sup | health subtree supervisor | convert | DCS-R1-UNRATIFIED |
| ehr_health | health worker (read-only readiness/probe aggregation) | convert | DCS-R1-UNRATIFIED |
| ehr_exec | campaign execution facade (corpus item -> gateway ingress -> ledger-view map; A|B protocol S4/S6) | convert | DCS-R1-UNRATIFIED |

## Escalations (labelled expected-red, never silently dropped — ADR-0004 rule 4)

| escalation | status | dcs |
|---|---|---|
| Python plugin ecosystem cannot express inside the no-Python boundary | escalate — expected-red; change request to principal recorded in ADR-0004 rule 4; does not block estate parity (service-map consumers are built-in-tool level) | DCS-R1-UNRATIFIED |
| Acceptance suite RP-2 expects `mnesia:system_info(is_running)` = `true`; measured on the pinned build it returns the atom `yes` (probe p9, 2026-12-31) — no implementation can satisfy the literal as written | escalate — expected-red; change request to the quality lane (suite r2 re-pin), NOT a builder local fix (org:D-058) | DCS-R1-UNRATIFIED |
| relx/rebar3 absent from the pinned host build | escalate — expected-red until the pipeline relx leg; release assembly is declarative here (relx.config + sys.config) and boot is rehearsed via scripts/build.sh + application controller | DCS-R1-UNRATIFIED |

## Build-leg byte choices (deviations, traced)

- Rows are `{Table, Key, RecordTuple}`; `read/2` returns the record tuple — the element positions the acceptance contract pins (epoch_state element(3)=current_epoch, element(4)=floor_n; claim element(5)=claimant).
- Secondary indexes deferred to the scale leg: v1 reads are composite-key foldl scans (storage design's own no-secondary-index note for messages; F30 headroom). No unique secondary index exists anywhere (CT-3); uniqueness lives exclusively in claims (rule 4).
- Mirror format: JSONL with hex(term_to_binary(...)) key/value fields — lossless replay source for reconcile (§6.3).
- Reconcile replays acked writes WITHOUT the floor gate (restoration of previously committed rows, §6.3 step 4); every NEW write path stays floor-gated (rule 1).
- `ehr_store_claims` (design §2) is folded into ehr_store_txn — claims logic is transactional glue inside the door, not a separate component.