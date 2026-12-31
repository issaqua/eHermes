# ADR-0006: Interface contract for the Mnesia storage leg (t_5983e246) and the acceptance-suite leg (t_fdf417fb)

- **Status:** Accepted (2026-12-31)
- **Deciders:** solution-architect@cell/foundation-services (Keystone), kanban t_17358e25
- **Baseline:** ADR-0001 pin; supervision tree per ADR-0002; behaviours per ADR-0003

## Context

Two downstream legs build against this architecture and must not invent contracts: the storage leg (erlang-developer, t_5983e246 — Mnesia with fail-closed writes and epoch fencing, per the principal's Mnesia-is-the-database requirement and measured facts recorded on its card) and the acceptance leg (quality-engineer, t_fdf417fb — red-from-birth suite derived from the ratified architecture, D-058). The interface list is the seam: named modules, named behaviours, named endpoints, named tables — so both legs compile against the same words.

## Decision — storage leg builds against

**Module/behaviour:** `ehermes_store` (behaviour, typespec-gated). Implemented inside `ehr_mnesia_sup` subtree only; no other module touches Mnesia directly (upstream precedent: single persistence door `persistence_assembly.py` → `persistence/core/`).

**Write-path contract (floor rules, from the storage card's measured facts — Mnesia commit is NOT durability; surviving minority accepts writes silently; crashed disc-copy rejoin collapses write sets per-node):**

1. `write(Table, Key, Value)` → `{ok, Epoch} | {error, {replicas_below_N, Attached, Active}} | {error, epoch_fence}`. Refuses unless N replicas attached AND active. Refusal is by the service, never by callers pre-checking.
2. Epoch fence: every write carries the node's current epoch; a rejoin with a stale epoch is rejected, never merged.
3. Global ids: **uuidv7 only**. Hand-rolled hex monotonic ids are forbidden in the spec and in the suite's checks.
4. Secondary indexes are NOT unique: an id-keyed **claims table** written in the same transaction as the row it claims. No DDL anywhere relies on unique secondary indexes.
5. Tables (v1 floor): `sessions`, `messages`, `jobs`, `kanban_boards`, `kanban_cards`, `claims`, `kv_config`, `epoch_state`. Indexes declared non-unique; claims enforce uniqueness transactionally.
6. Durability belongs to the **Git mirror**, not the commit. Health endpoint exposes per-node `where_to_write`/`where_to_commit` plus row digests; divergence alarm + post-degradation reconciliation of acked writes are v1 features of this leg.
7. **Readiness/health probes are read-only** and must never call `table_info(records,status)`-class introspection in a way that can force-delete a healthy schema (measured trap on the storage card). Probe served by `ehr_health_sup`, reading cached state only.

**Host-build constraints the leg designs around (measured, on its card):** OTP 29 at `/opt/data/erlang` (`. /opt/data/erlang/env.sh`; export LD_LIBRARY_PATH first under set -u); `gen_tcp:recv` broken on host build → passive-listener pattern; no `base16`; `json:encode` returns iodata; in-cluster leg on k3s StatefulSets (podManagementPolicy Parallel, headless service publishNotReadyAddresses, ordinal-FQDN node identity, never pod IP).

## Decision — acceptance leg builds against

The suite derives checks from these documents, never from builder-reported behaviour:

| Check family | Source clause |
|---|---|
| no-Python boundary (tree scan + pipeline gate re-run) | ADR-0004 rules 1–2 |
| supervision tree shape (root one_for_one, strategies per ADR-0002) | ADR-0002 decision block |
| behaviour conformance (six behaviours, no seventh without an ADR) | ADR-0003 |
| fail-closed write refusal under replicas < N; epoch-fence rejection on stale-epoch rejoin | ADR-0006 write-path rules 1–2 |
| uuidv7 monotonicity/partition safety; claims-table same-transaction | ADR-0006 rules 3–4 |
| read-only probes (no schema mutation under probe load) | ADR-0006 rule 7 |
| parity map: every `convert`/`change` row has an implemented module; `escalate` rows are expected-red and labelled | ADR-0004 rule 4 + design-doc inventory |
| DCS unratified markers present per module; chaos/malice external | ADR-0005 rules 2–3 |

Suite mechanics: pinned suite id + sha256 recorded at authoring; certification by parent-run reproduction, never builder-reported numbers; chaos/malice tests in the external separate surface (both families); quality acceptance signature additive to operational acceptance (org:D-148).

## Options considered

1. **Let each leg negotiate its own interface at build time.** Rejected: two legs inventing two vocabularies for the same seam is the shadow-architecture failure mode; the contract is the architecture's deliverable, not the builders'.
2. **Storage contract as an Erlang `.hrl` include shipped pre-build.** Rejected for v1: the storage leg authors the implementation and the behaviour typespecs land with it — this ADR fixes the *names and semantics*, the leg fixes the bytes; acceptance checks names/semantics, not file layout.
3. **Acceptance suite derived from upstream Python tests.** Rejected: D-058 — upstream tests are the maker's (upstream's) verification; eHermes acceptance derives from the ratified architecture clauses above.

## Consequences

- Storage leg and build leg cite ADR-0006 rule numbers in commits; divergence between implemented behaviour and a rule is a change request, not a local fix.
- Acceptance leg is red-from-birth against the pre-build tree by construction (checks name modules that do not exist yet).
- Any amendment to write-path semantics supersedes this ADR (new number); both legs re-pin to the superseding record.