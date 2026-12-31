# EXTERNAL chaos/malice surface — ACC-EHERMES-001 companion (cited, not embedded)

**Status:** REGISTERED at authoring (2026-12-31, AEDT) by quality-engineer@task/t_fdf417fb.
**Binding clause:** org:D-2128 + ADR-0005 rule 3 — chaos/malice tests live **external and
separate for BOTH families** (chaos family AND malice family); never inside `src/` and never
inside the deterministic acceptance suite. Task body (t_fdf417fb): "Chaos/malice tests must be
external and separate from the deterministic suite (settled family clause, both families)."

## Families defined here (never run by `qa/ACC-EHERMES-001/run_suite.sh`)

| Family | Scope | Examples (post-build) |
|---|---|---|
| chaos | fault injection against a live cluster: node kill mid-write, replica detach during commit, network partition, stale-epoch rejoin refusal (storage doc §4.2 — the deterministic suite covers only the fence-issue half, FW-2), stale-disc-copy rejoin collapse (the 2026-11-12 measured failure mode, F2/F3/F4), TB-2/F27 kill-mid-write claims+row atomicity, crash-restart of any of the ten subtrees | kill -9 a Mnesia node mid-transaction; verify acked writes reconcile via the Git mirror; partition minority and assert writes are refused, not silently accepted; rejoin a fenced node with a stale epoch and assert {error, epoch_fence}, never a merge |
| malice | adversarial inputs against the service surface: forged epochs, oversized/malformed rows, claim-squatting (pre-planting claim keys), catalog sha-pin tampering, env/scope escape attempts (HX001/HX002 leak class), unauthorized tool invocation | write with attacker-chosen epoch; claim key collision attempts; profile-scope bleed probes |

## Separation rules

1. The deterministic suite (`qa/ACC-EHERMES-001/`) must never source or invoke this
   directory — enforced by check DCS-2 (grep over the deterministic suite's executable
   bytes for `run_external`). EXT-1 verifies this manifest's existence by path; that is a
   citation, not an execution, and is the only permitted reference.
2. This surface runs only via `run_external.sh` as a **separate invocation**, against a
   deliberately disposable node/cluster, never against estate production state.
3. Results land outside the authoring tree; verdicts for chaos/malice are reported as a
   separate record and are **additive** to the deterministic verdict (org:D-148 two-signature
   discipline applies at handover: quality-acceptance signature + cell operational-acceptance
   signature).
4. Pre-build status: NOT-RUN (no live target exists). This manifest registers the families and
   the separation contract now, at authoring, so the external surface is pinned before the
   build leg ships.

## Runner

`run_external.sh` — refuses to execute inside the deterministic suite context; post-build it
drives chaos/malice probes against `EHERMES_NODE_URL` (disposable target only). Pre-build or
without a target: exits 0 with NOT-RUN note (external surface is cited by the deterministic
suite via EXT-1, never executed by it).
