# ADR-0007: Fold spec for CHG-2026-1217-02 — dispatch-side infra-failure exemption lands in eHermes Erlang; no upstream PR

- **Status:** Accepted (2027-01-01)
- **Deciders:** solution-architect@cell/foundation-services (Keystone), kanban t_e5eeecd9
- **Baseline:** ADR-0001 pin (v1.1.2@d8778557); ADR-0003 row K (`ehr_kanban_sup`: board store + dispatcher loop + temporary workers); ADR-0004 rules 1–2 (no-Python boundary, t_c9fe8ef1 contract); ADR-0006 write-path rules 1–7 + acceptance check families
- **Certified input (read-only):** `business-process/change-management/CHG-2026-1217-02-dispatch-infra-failure-exemption.md` in `/opt/data/repo/hermes_agent` (§2 semantics C1–C4, §3 patch+guard, §5 risk/abort triggers); ratified 2026-12-17 (register D-1732, verdict approve, principal). Certified branch `fix/chg-2026-1217-02-pr-base-caafe538` @ `1be3d2a34bbdf02d8c0403ccab8c458c301a616e` on origin `github.com/issaqua/hermes_agent` — durable reviewable artefact only.

## 1. Context

The principal ruled 2027-01-01 (Marcus verbatim): **"We will not be making/requesting changes to upstream hermes_agent - we will have to fold the required changes into the eHermes task."** The upstream-PR path is VOIDED (kanban t_b59ef967 completed as voided). The CHG record certifies the dispatch-side exemption semantics; nothing was applied upstream. eHermes must carry the semantics in Erlang only (ADR-0004), built **strictly to this spec** — the implementer must not re-derive certified semantics from the patch. This ADR is the authoritative fold specification: mapping table (§3), sha256 verification results (§2), abort triggers (§5), and the explicit no-upstream-PR statement (§1, §6).

## 2. sha256 verification (2027-01-01, this fold — every pin matches; zero mismatches, so no verification abort trigger fires)

| Artefact | Pinned sha256 | Measured sha256 | Result |
|---|---|---|---|
| `infra-exemption.patch` (t_06b577e2 workspace) | `19a76d2d343588bd5a9d2c087e0901c0995679b84943fcfeed0548d94f499b0b` | same | MATCH |
| Proposed variant `patch/proposed/kanban_db_dispatch.py` | `5fb35a856238ee79fa8fe70c084da9717b71164b04ddb41f9b679784ca8b6719` | same | MATCH |
| Apply reproduction: live base bytes + `git apply -p1` patch | — | `5fb35a85…` (byte-for-byte == proposed) | MATCH |
| Base bytes `patch/base/kanban_db_dispatch.py` | `a6a29f18e22626f21af1cc7bffd5c7a7b386af135e7a4a24e2b49b5617765b0b` | same | MATCH |
| Live install `/opt/hermes/hermes_cli/kanban_db_dispatch.py` | `a6a29f18…` (CHG §3 pin) | same | MATCH |
| `/opt/hermes/install-stamp.json` commit | `caafe5389ae585ef77387a962aee05b1bcf17029` | same | MATCH |
| Certified branch head, `git ls-remote` origin | `1be3d2a34bbdf02d8c0403ccab8c458c301a616e` | same | MATCH |
| File at certified branch head | `5fb35a85…` | same | MATCH |
| File at base commit `caafe5389ae5…` | `a6a29f18…` | same | MATCH |
| Reference only (not pinned by CHG): `test_infra_exempt_guard.py` | — | `0844613fb7d4eb7cdd2c0766bec1ddd7f18889b4f0197b9cc54c1d8b85054677` | recorded |

Branch diff base..head touches exactly 2 files (`hermes_cli/kanban_db_dispatch.py` +228/−16, `test_infra_exempt_guard.py` +426) — consistent with CHG §3 (single source file + guard suite). Guard battery result as certified: base 14/14 exit 0, proposed 19/19 exit 0 (V1–V5).

## 3. Mapping table — certified semantics → concrete eHermes modules / functions / config keys

Module names are fixed here (ADR-0006 context: the contract is the architecture's deliverable, not the builders'). All store access goes through `ehermes_store` only; writes ride the ADR-0006 path unchanged (journal + row digest + floor + epoch fence); ids are uuidv7 via `ehr_store_ids:new_id/0` (rule 3); no DDL uniqueness anywhere (rule 4).

| # | Certified semantics (CHG §) | eHermes landing | Config key / env |
|---|---|---|---|
| M1 | **S1** event class: `worker_lost` reason `managed_worker_failed`, and/or paired `crashed` exit_code=1 + attempt_note prefix `"managed worker lost: managed_worker_failed"` (§2 C1) | `ehr_kanban_accounting:classify/1` reads append-only `kanban_events` rows for the dead run | — |
| M2 | **S2** ordered marker set, first-match-wins, exact bytes: `worker_receipt_timeout` · `Failed to refresh session turn lease` · `Kanban owner refused: Kanban execution unknown; retained by owner` · `EOFError` · `TimeoutError` (§2) | module attribute `?INFRA_LOSS_MARKERS` in `ehr_kanban_accounting` — order frozen, never reordered | — |
| M3 | **S3** owner pid stable claim→loss via claim_lock `host:pid`; mismatch → counted (excludes I-1591 post-restart class) (§2) | `ehr_kanban_accounting:owner_pid/1` (regex `:(\d+)$` on claim_lock) compared against the loss record's claim_lock | — |
| M4 | **S4** errors.log corroboration ±60 s — escalation evidence only, **never required to exempt** (§2) | best-effort read from `telemetry` table; absence never blocks exemption | — |
| M5 | Short-circuit flags: protocol_violation / terminal_provider / rate_limited → classify None, count as today (§2 guards) | `ehr_kanban_accounting:classify/1` pre-check, before S1 | — |
| M6 | **C1** exempt requeue via the shipped infrastructure path: counter untouched, breaker never trips; stamps `infrastructure: true` + `infra_signature` + `infra_requeue_ordinal` on event and run (§2) | `ehr_kanban_accounting:record/2` exempt branch → `ehermes_store:write(kanban_events, …)`; requeue through `ehr_kanban_dispatch` respawn path (spawn-refusal precedent #114720 semantics, no new accounting path) | — |
| M7 | **C2** per-card per-signature cap 2; deaths 1–2 exempt; 3rd same-signature death → sticky block + **exactly one counted hit** + no blind retry (§2) | `ehr_kanban_accounting:exempt_count/2` counts `kanban_events` (kind `crashed`, `infrastructure = true`, same `infra_signature`) — append-only so stable across ticks; cap is attribute `?INFRA_EXEMPT_CAP = 2` (ruling-fixed, NOT config); at cap: card status → `blocked`, one `gave_up` event (sticky, `infra_cap_exceeded: true`), force-trip independent of effective limit | — |
| M8 | **C3** infrastructure_cooldown spacing; guard extended to crashed runs (V5: cooldown observable post-requeue) (§2) | `ehr_kanban_dispatch:respawn_guard/1`: latest run outcome ∈ {`spawn_failed`, `crashed`} + `infrastructure` stamp + `ended_ms` within cooldown → defer requeue | app env `rate_limit_cooldown_ms`, default `300000` (upstream `DEFAULT_RATE_LIMIT_COOLDOWN_SECONDS = 300`) |
| M9 | **C4** cap escalation: `infra_cap_escalation` event + incidents-board card, assignee incident-manager, idempotency key `infra-requeue-cap-{task_id}-{window}`, 60-min dedupe, best-effort never raises into accounting (§2) | `ehr_kanban_accounting:escalate/2`: claims row `{<<"infra">>, <<"cap-ticket">>, <<Key/binary>>}` written **in the same transaction** as the `infra_cap_escalation` event (ADR-0006 rule 4 transactional uniqueness = the idempotency mechanism); card minted via `ehr_kanban:create_card/2` on the `incidents` board | window bucket = `erlang:system_time(milli_seconds) div 3600000` (≡ upstream `now // 3600`) |
| M10 | **Kill-switch** `HERMES_KANBAN_INFRA_EXEMPT=0` restores pre-change accounting without redeploy (§2, V4) | `ehr_kanban_config:infra_exempt_enabled/0` — `os:getenv("HERMES_KANBAN_INFRA_EXEMPT")` read **at every decision point** (precedent `ehr_model.erl:87`); default enabled; only exact `"0"` disables (≡ upstream `!= "0"`) | env `HERMES_KANBAN_INFRA_EXEMPT` |
| M11 | **Unchanged counting** for all non-matching deaths (§1 reconciliation + guards): generic effective limit 2; systemic (≥3 identical error fingerprints) sticky limit 1; quota walls never counted; terminal provider sticky at first occurrence | `ehr_kanban_accounting:record/2` default branch: death count derived from `kanban_events` (kind `crashed`, `infrastructure ≠ true`) per card; `trip` when deaths_before + 1 ≥ effective_limit. The `kanban.failure_limit` config knob is **not wired** into crash accounting — CHG §1 documents it inert for this path upstream; wiring it is a separate change class | — |
| M12 | Guard battery V1–V5 (base 14/14, proposed 19/19) adapted to eHermes layout (§3) | escript contract guard under `test/` on the disposable-node harness (`test/contract_test.escript` precedent); zero Python (ADR-0004 rule 1); pipeline no-Python gate re-run is an acceptance check (ADR-0006 family 1) | — |
| M13 | Abort triggers T1–T4 observability (§5) | events/stamps emitted by M6–M9 make each trigger machine-checkable estate-side (watchdog cron 1020240bb461 precedent); blocked-card rate via `telemetry` table | — |

**Store schema extension (scoped):** new tables `kanban_runs`, `kanban_events` added to `ehr_store_txn` `?ALL_TABLES`/`?DATA_TABLES`; new records `#kanban_run` (id, card_id, outcome, claimant, claim_lock, error_text, fingerprint, infrastructure, infra_signature, started_ms, ended_ms, epoch) and `#kanban_event` (id, card_id, board_id, kind, outcome, error_text, fingerprint, infrastructure, infra_signature, infra_ordinal, sticky, payload, created_ms, epoch) in `ehermes.hrl`. This extends the ADR-0006 rule-5 v1 floor table set **without amending write-path semantics** (rules 1–7 unchanged); cited, not superseded. eHermes has no failure-counter accounting today (`ehr_kanban:run_prompt/2` only moves cards done/error) — this fold builds the accounting layer and layers the exemption on top.

## 4. Upstream artefacts → Erlang/OTP expression (no-Python-in-tree constraint)

The t_c9fe8ef1 contract (ADR-0004 rule 1: zero `.py` files, zero Python in build/test/CI scripts, enforced by pipeline gate; acceptance leg re-runs it independently per D-058) governs every row:

- **`infra-exemption.patch`** → semantics only; the bytes never enter the eHermes tree. The certified branch diff (base..head, §2) is the semantic-parity review reference.
- **`test_infra_exempt_guard.py`** (sha `0844613f…`) → adapted as an Erlang/escript contract guard on the disposable-node harness (M12). No Python test harness exists in-tree.
- **Live install bytes / `install-stamp.json` / image-digest lane** → not applicable: eHermes builds from source (`relx.config`, `scripts/build.sh`); there is no CI docker distribution to pin for this fold. Rollback order per CHG §5: kill-switch env first (no redeploy), then revert the eHermes commit and rebuild.
- **`task_events`/`task_runs` SQLite tables** → `kanban_events`/`kanban_runs` Mnesia tables via the single `ehermes_store` door (§3 schema extension).
- **`hermes kanban --board incidents create` subprocess ticket** → in-tree `ehr_kanban:create_card/2` on the incidents board (ADR-0004 rule 2 external-process allowance is NOT invoked).
- **`os.environ` kill-switch** → `os:getenv` at decision time (M10) — the no-redeploy property is preserved exactly.
- **D-008 ladder timing** (Sev-1 30-min / Sev-2 4-h hops / Rex by 2 h / unresolved-at-Rex pages principal) → estate-side escalation surface consuming the emitted events + tickets; out of eHermes-tree scope, named here so the fold does not silently drop it.

## 5. Abort triggers (CHG §5, armed at apply — verification in §2 fired none)

1. An exempted card re-dies with the same signature beyond the cap **without escalating** → abort, re-inspect C2 (machine-checkable: `infra_cap_exceeded` event present without matching `infra_cap_escalation` + incidents card).
2. A guard case (protocol violation / terminal provider / owner restart / non-matching crash) **stops counting** → abort, classification too wide.
3. The blocked-card rate does not drop during a wave while the fault is active → investigate before widening (V6).
4. The exemption fires on a card whose owner pid changed (**S3 leak**) → abort.

Rollback: kill-switch `HERMES_KANBAN_INFRA_EXEMPT=0` (no redeploy) first; then revert the eHermes commit + rebuild.

## 6. Options considered

1. **FFI / port-driver the Python patch into eHermes.** Rejected: ADR-0004 rule 1 hard boundary — smuggles a Python runtime through the back door.
2. **Re-derive semantics from the CHG record alone, without pinning the patch bytes.** Rejected: the patch is the certified bytes; §2 pins its sha256 and §3 maps its exact marker order, flags and dedupe rule — derivation risks drift from ratified semantics.
3. **Wire the inert `kanban.failure_limit` knob into crash accounting while here.** Rejected as scope creep: CHG §1 documents the knob inert for crash accounting; the exemption targets exactly the path that fires (effective_limit 2/1). Changing limit semantics is a separate change class requiring its own ratification.

**No upstream PR is in scope** (principal ruling 2027-01-01, verbatim in §1; t_b59ef967 voided). This fold lands local-only at `issaqua/eHermes`; the certified branch stays a durable reviewable artefact on `issaqua/hermes_agent`.

## 7. Consequences

- Implementation card t_53816fb8 builds strictly to this spec; semantic parity is reviewable against the certified branch diff only — no re-derivation.
- Acceptance gate: adapted guard battery (M12) passes in eHermes layout; dialyzer typespec-gated clean; existing dispatch tests pass; parity evidence logged per `docs/AB-PROTOCOL-2026-12-31-r1.md` §3 pin rule — evidence file `docs/FOLD-PARITY-CHG-2026-1217-02.md` must carry the fold commit digest (the tested bytes, never "current main"), guard results V1–V5, and the §2 verification table reference.
- D-058: quality-engineer verification leg follows delivery (separate card); this seat never closes its own verification.
- Any divergence between implemented behaviour and this spec is a change request against this ADR — superseded by a new number, never edited in place.