# ADR-0002: One OTP application, root one_for_one, per-subtree strategies — the eHermes supervision tree

- **Status:** Accepted (2026-12-31)
- **Deciders:** solution-architect@cell/foundation-services (Keystone), kanban t_17358e25
- **Baseline:** upstream pin per ADR-0001 (d8778557d325ba4ad5c7da02ec9717c7e7b72e66)

## Context

Upstream hermes-agent v1.1.2 is a single Python process family: an asyncio gateway event loop with a thread-pool executor for agent work (`gateway/run.py`), one supervised ticker thread iterating profiles sequentially (`cron/scheduler_thread.py`, invariant: ONE thread, never N), synchronous turn loop (`agent/conversation_loop.py`), and a SQLite-backed persistence door (`persistence_assembly.py` → `persistence/core/`, `persistence/sqlite/`). Upstream design rules that bind any conversion: one gateway per host serves every profile (AGENTS.md); per-conversation prompt caching is sacred — mutating past context mid-conversation breaks the cached prefix (AGENTS.md); state.db only via the persistence assembly door. The estate requires Mnesia as the database back end with fail-closed writes (storage leg t_5983e246) and DCS r1 R5 whitelists Erlang for deterministic code (proposal, unratified — see ADR-0005).

Forces in tension: (a) OTP's fault isolation favours small independent subtrees; (b) shared Mnesia state with epoch fencing favours restart coherence; (c) session loss must not take the gateway down; (d) a channel adapter crash must not stop cron or kanban.

## Decision

One OTP application `ehermes`, release-assembled (relx/sys.config), root supervisor **one_for_one**. Children (strategies in brackets):

```
ehermes_app
└── ehr_root_sup (one_for_one)
    ├── ehr_mnesia_sup (one_for_one)      Mnesia schema init + store servers; isolated subtree
    │                                      implements ehermes_store (ADR-0006); fail-closed writes
    ├── ehr_config_sup (one_for_one)      config/secrets gen_server, ETS-backed; read-only probes
    ├── ehr_model_sup (one_for_one)       provider registry + dynamic connection pools
    │                                      implements ehermes_model (OpenAI-completions wire)
    ├── ehr_session_sup (simple_one_for_one)  ONE agent session process per conversation;
    │                                      children temporary (session death ≠ app failure)
    ├── ehr_tool_sup (one_for_one)        tool registry gen_server; tool invocations temporary
    ├── ehr_gateway_sup (one_for_one)     channel adapters (dynamic per enabled channel),
    │                                      HTTP ingress, gateway status stamp
    ├── ehr_cron_sup (one_for_one)        ONE scheduler process iterating profiles sequentially
    │                                      (port of cron/scheduler_thread.py invariant); job
    │                                      runners temporary; tick lock per home
    ├── ehr_kanban_sup (one_for_one)      board store + dispatcher loop; workers temporary
    ├── ehr_skills_sup (one_for_one)      skill index + curator
    └── ehr_health_sup (one_for_one)      health/readiness endpoint — READ-ONLY (storage-leg rule)
```

Rules:

1. **Root is one_for_one, not one_for_all.** A Mnesia schema hiccup must not restart live channels; isolation is the point of the tree. The mnesia subtree is deliberately first and isolated so schema init ordering is explicit.
2. **Sessions are temporary children** of a simple_one_for_one supervisor. Upstream turn lease (`agent/turn_facade_lease.py`) maps to the session process lifetime; a crashed session is reported, not escalated.
3. **Profile scope travels in the message, never in process-global state.** Upstream's HX002/HX004 leak class (os.environ/module globals holding the launch profile — AGENTS.md "Rules that apply everywhere") is designed out: every gen_server call carries an explicit profile/scope tag; no module attributes of mutable state.
4. **Prompt-cache invariant is structural:** session context is immutable inside the session process; the only mutation path is the compression module (port of `agent/compaction/`), mirroring upstream's single exception.
5. **Health endpoint is read-only** and must never call schema-mutating Mnesia introspection (storage-leg measured trap: a `table_info(records,status)` exit once force-deleted a healthy schema).

## Options considered

1. **Multiple OTP applications (ehermes_core, ehermes_gateway, ehermes_cron).** Rejected for v1: cross-app supervision for shared Mnesia state adds release coupling with no isolation gain at estate scale (single node, one gateway per host — upstream rule). Can be split later without changing behaviours.
2. **Root one_for_all.** Rejected: restarts every channel and session on any child failure — violates "never lose the user's work" (AGENTS.md) for a config-reload-class fault.
3. **All-rest-for-one session tree (sessions under gateway).** Rejected: couples channel availability to conversation state; upstream keeps gateway and agent work in separate executors for the same reason (`gateway/run.py` run_in_executor).

## Consequences

- Build leg (t_c9fe8ef1) implements exactly these child modules and strategies; the tree is an acceptance-suite check (t_fdf417fb derives it from this ADR).
- Live upgrade path: each subtree is hot-code-swappable in isolation; pipeline-rehearsed live upgrades are a build-leg gate.
- Mnesia subtree owns write-path fail-closed semantics (ADR-0006); the rest of the tree treats the store as an API, never touching Mnesia directly.