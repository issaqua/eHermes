# ACC-EHERMES-001 r1 — independent acceptance suite (deterministic family)

**Suite id:** `ACC-EHERMES-001` · **Revision:** r1 · **Status:** AUTHORITATIVE — pinned at
authoring; builder may not modify these bytes to pass (org:D-058). Any edit requires a
quality-lane edit row with cause and a re-issue at r2 with a fresh pin; **silent re-pin is
forbidden** (cite-time sha vs run-time sha is the detector; mismatch without an edit row =
GATE-0 FAIL).

**Authored by:** quality-engineer@task/t_fdf417fb (acceptance side; did not build eHermes —
D-058 maker != verifier). **Date:** 2026-12-31 (AEDT). **Red-from-birth by design**
(org:D-146 TDD inversion): authored before the build leg (t_c9fe8ef1) and the storage leg
(t_5983e246) ship; failing against the pre-build tree is proof of correct sequencing.

**Digest pin:** per-file sha256 in `pins.txt` (relative to repo root). `pins.txt`'s own
digest is recorded on kanban card t_fdf417fb (cite comment + completion metadata) — a file
cannot carry its own digest.

**Sources (never builder-reported behaviour):**
- `docs/architecture/ehermes-architecture-2026-12-31.md` @ issaqua/eHermes `3d6685b` (design doc; §2 parity scope from service-map consumers, §4 capability inventory)
- `docs/adr/ADR-0001..0006` @ same commit (ADR-0006 = storage + acceptance interface contract)
- `docs/design/storage-mnesia-2026-12-31.md` @ `a269897` (Mnesia storage design, t_5983e246 — §3 schema, §4 fail-closed gate, §5 uuidv7, §6 durability/alarm, §11 ratified callback names; landed during authoring, digest pinned in pins.txt)
- estate service map `business-process/ops/service-map/map.yaml` @ hermes_agent `e7efdffb8ba5`, sha256 `b22db383dba5af300c3987467dfaa2b80c35d110766e6fb2211d7b3b7a42331e` (parity scope measured from the map, per principal ruling 2026-12-31)
- Check traces cite ADR-0006 rule numbers AND the storage-doc section encoding them. If a later
  ADR supersedes ADR-0006 semantics, both legs re-pin to the superseding record — never a
  silent edit here.

## Check families and trace (full clause per row in `checks.tsv`)

| Family | Checks | Clause |
|---|---|---|
| gate | GATE-0 digest pair | ADR-0006 suite mechanics; org:A-358 |
| no-python | NB-1..3 | ADR-0004 rules 1–2; design doc §5 (acceptance re-runs the build-leg gate independently) |
| tree | TS-1..4, TS-DYN | ADR-0002 decision block + rules 1–2 |
| behaviour | BC-1..7 | ADR-0003 six behaviours; no seventh without an ADR |
| fail-closed | FW-1..2 | ADR-0006 write-path rules 1–2 |
| uuidv7 | UI-1..2 | ADR-0006 write-path rule 3 |
| claims | CT-1..3 | ADR-0006 write-path rules 4–5 |
| probes | RP-1..2 | ADR-0006 write-path rules 6–7; ADR-0002 rule 5 |
| parity | PM-1..3 | design doc §2/§4; ADR-0004 rule 4 (escalate rows labelled expected-red, never silently dropped) |
| dcs | DCS-1..2 | ADR-0005 rules 2–3; org:D-2128 |
| family | EXT-1 | ADR-0005 rule 3 — chaos/malice external for BOTH families, cited not embedded (`qa/EXTERNAL-CHAOS-MALICE/`) |

## Verdict rule

`verdict.sh compute_verdict` — any FAIL ⇒ suite FAIL. `EXPECTED-RED` rows are labelled and
never flip the verdict (ADR-0004 consequence: escalate rows are expected-red until ruled, and
the suite must say so). SKIP is treated as FAIL (no silent skips). The formula is shared by
`run_suite.sh` and `prove_red.sh` — no demo/production divergence.

## Prove-red (ACTIVE, not assumed)

`run_suite.sh --prove-red` → `prove_red.sh`: three side-effect-free demonstrations
(dead dynamic endpoint flips dynamic rows; tampered digest pin flips GATE-0; synthetic broken
check flips the verdict, intact control stays PASS). Exit 0 iff every broken input flipped.

## Test contract the build leg must expose (names fixed NOW, pre-build)

ADR-0006 fixes module/behaviour/table/endpoint names; the storage design doc
(`docs/design/storage-mnesia-2026-12-31.md` §11, landed a269897) fixes the `ehermes_store`
callback bytes the dynamic checks compile against:

- `write(Table, Key, Value)` → `{ok, Epoch} | {error, {replicas_below_N, Attached, Active}} | {error, epoch_fence}` (rule 1; refusal by the service, in-transaction gate §4.1 — never caller pre-checks).
- `read(Table, Key)` → `{ok, term()} | not_found`.
- `claim(Scope, Kind, Key, Claimant)` → `ok | {error, already_claimed}` (rule 4; claims tuple key `{Scope,Kind,Key}` §3.5, written same-transaction as the row it claims, TB-2).
- `new_id()` → 16-byte uuidv7 binary `<<Ts:48, 7:4, ...>>` (§5; hand-rolled — the `uuid` module is ABSENT on the pinned build; F13).
- `health_snapshot()` → map with `where_to_write`, `where_to_commit`, digest heads (§6.1; cached state only, rule 7).
- `fence(Reason)` → `{ok, Epoch}` (operator, §6.3 step 1 — FW-2 calls this on the disposable target; it bumps `epoch_state` by design).
- Live tree queryable: `supervisor:which_children(ehr_root_sup)` exposes the ten ADR-0002 subtrees.

**Target topology:** FW-1 requires the refusal path to be exercisable — run dynamic checks
against a **single-node disposable** target (attached < floor N). A topology where
attached >= floor makes FW-1 FAIL by design (no silent pass); degraded-cluster refusal is
the external chaos family's job.

Any divergence (undef, bad arity, unexpected shape) is a loud FAIL row — divergence between
implemented behaviour and a rule is a **change request to project-engineer, not a local fix**
(ADR-0006 consequences), and the builder must not edit this suite to pass.

## Running

```
qa/ACC-EHERMES-001/run_suite.sh [results.tsv]        # full run (static + dynamic)
EHERMES_NODE_URL=<node@host> run_suite.sh            # dynamic rows against a live node
qa/ACC-EHERMES-001/run_suite.sh --prove-red          # red-from-birth self-test
qa/EXTERNAL-CHAOS-MALICE/run_external.sh             # SEPARATE invocation — never part of the deterministic verdict
```

Results never land beside the pinned authoring bytes (default: session scratch dir).
Certification is by **parent-run reproduction** (this seat re-runs; never builder-reported
numbers), with the digest-pair line (cite vs run) in the acceptance record. Quality-acceptance
signature at handover is **additive** to the cell's operational-acceptance signature (org:D-148);
this suite never closes its own verdict (D-058 — the receiving cell closes).
