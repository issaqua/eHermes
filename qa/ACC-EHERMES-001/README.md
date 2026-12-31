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
- estate service map `business-process/ops/service-map/map.yaml` @ hermes_agent `e7efdffb8ba5`, sha256 `b22db383dba5af300c3987467dfaa2b80c35d110766e6fb2211d7b3b7a42331e` (parity scope measured from the map, per principal ruling 2026-12-31)
- The Mnesia storage design doc (t_5983e246) lands **after** this suite by design; its contract
  is ADR-0006's rule numbers, which this suite traces to. When the storage doc lands, checks
  re-trace to its rule ids only if ADR-0006 is superseded by a new numbered ADR (then both
  legs re-pin — never a silent edit here).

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

ADR-0006 fixes module/behaviour/table/endpoint names; the dynamic checks additionally require
these `ehermes_store` hooks so acceptance can exercise rules 1–7 without builder internals:

- `write(Table, Key, Value)` → rule-1 shape `{ok, Epoch} | {error, {replicas_below_N, Attached, Active}} | {error, epoch_fence}`; `Key = undefined` ⇒ service assigns a uuidv7 id.
- `write(Table, Key, Value, Epoch)` — explicit-epoch form for fence testing (rule 2).
- `current_epoch/0` → integer.
- `new_id/0` → uuidv7 (binary or string; 32 hex after dash strip).
- `claim_write(ClaimId, Table, {Key, Value})` → `{ok}` commits row + id-keyed claims row in ONE transaction; duplicate `ClaimId` ⇒ `{error, claim_conflict}` with **no partial row** (rule 4).
- `read(Table, Key)` → value or `{error, not_found}`.
- `health/0` → map/proplist with `where_to_write`, `where_to_commit`, row-digest keys (rule 6).
- Live tree queryable: `supervisor:which_children(ehr_root_sup)` exposes the ten ADR-0002 subtrees.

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
