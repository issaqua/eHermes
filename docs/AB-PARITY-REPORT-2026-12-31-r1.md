# eHermes A|B Parity Report — r1

**Doc id:** `AB-PARITY-REPORT-2026-12-31-r1`
**Date:** 2026-12-31 (AEDT)
**Authored by:** quality-engineer@task/t_c6f03a76 (certifying seat; certification by parent-run reproduction, org:D-058)
**Governing protocol:** `docs/AB-PROTOCOL-2026-12-31-r1.md` @ commit 843b6ac, sha256 `c982da6c17a265a0ecc7019fa3293aa75c1b4a2a529ff4c28a045dc951524323` (run-time sha verified == cite-time sha)
**Verdict:** **INCONCLUSIVE** (cause below) — completeness threshold **FAIL**, reported as a fail, **not waived**. Acceptance-suite certification leg: **PASS 31/31** (parent-run, r3 bytes).

---

## 1. Pins and citations (all verified at run time, 2026-12-31)

| Item | Value | Verification |
|---|---|---|
| Protocol doc | `docs/AB-PROTOCOL-2026-12-31-r1.md` @ 843b6ac | sha256 `c982da6c…51524323` == cite (t_15438f4c comment 292) |
| Arm A (baseline) | `NousResearch/hermes-agent` tag `v1.1.2` | `git ls-remote`: tag object `e143806669d1f8ae13c5d965afc4959afe017f7a`, **peeled commit `d8778557d325ba4ad5c7da02ec9717c7e7b72e66`** == protocol/ADR-0001 pin; no re-issue needed |
| Arm B (under test) | `issaqua/eHermes` repo HEAD `29903fa` | `git ls-remote origin main` == local HEAD; `src/ ebin/ test/` byte-identical to build-leg pin `5a35ebb88bbba138886173d1faa40a19ef17c91b213f6f356792d70f54fbed54` (`git diff --stat 5a35ebb..HEAD` empty) — the suite executed the build leg's code bytes |
| Acceptance suite | `ACC-EHERMES-001` **r3**, `qa/ACC-EHERMES-001/` | pins.txt self-digest `90955e6f7dd8ddb0954fc2d5c69d4cab533950977e4adc9fb1aff55eccd93802` — **first citation here** (prior attempt run 298 crashed before citing r3; r3 was committed+pushed pre-citation per its pins.txt edit row). GATE-0 verified all 16 pinned files cite-time == run-time |
| Service map (parity scope source) | `business-process/ops/service-map/map.yaml` @ hermes_agent `e7efdffb8ba5` | sha256 `b22db383dba5af300c3987467dfaa2b80c35d110766e6fb2211d7b3b7a42331e` |

Suite revision lineage (pins.txt edit rows, all cause-recorded): r1 `a5406ea` → r1 alignment `f9a3966` (storage doc §11 landed mid-authoring) → r2 `9dedc90` (two harness bugs measured by build leg t_c9fe8ef1 comment 303) → r3 `29903fa` (RP-2 literal `true`→`yes`, measured). The r2 verdict `FAIL|1 of 31` stands as superseded evidence of the RP-2 harness bug; **this r3 run is the verdict against r3 bytes.**

## 2. Acceptance-suite certification (parent-run — the certifying seat's own run)

- **Run:** 2026-12-31T09:45:51Z, host OTP 29.0.4 (`/opt/data/erlang/env.sh`), runner node `acc_runner@127.0.0.1` cookie `nocookie`, disposable target node `acc_target@127.0.0.1` (single-node topology, `replica_floor 2`, fresh mnesia dir, background timers stretched — mirrors `test/contract_test.escript` env overrides exactly).
- **Result:** `PASS | 0 FAIL / 0 SKIP of 31 rows` (runner exit 0). Results file sha256 `d31114ddd3c98c0c8c5b5f5eb008ef226b189c53f437167bbd41586dad01dc2d` (`acc-ehermes-001-results-20261231T094551Z.tsv`, attached to card t_c6f03a76).
- **Per-family (all 31 rows PASS):** gate GATE-0 (digest pair); no-python NB-1/NB-2/NB-3; tree TS-1..4 + TS-DYN; behaviour BC-1..7; uuidv7 UI-1/UI-2; claims CT-1..3; parity PM-1..3; dcs DCS-1/DCS-2; family EXT-1; fail-closed FW-1/FW-2; probes RP-1/RP-2.
- **No-Python gate EXERCISED, not claimed:** NB-1 zero `.py` in tree; NB-2 no Python invocation in build/test/CI/qa scripts; NB-3 build-leg gate `scripts/ci/check_no_python.sh` re-run **independently** by this seat (D-058) — PASS.
- **Fail-closed write behaviour EXERCISED live:** FW-1 measured the rule-1 refusal shape `{error,{replicas_below_N,_,_}}` against the running node on a single-node floor-2 topology (a topology where attached >= floor would have FAILED the check — no silent pass); FW-2 measured fence issuing a fresh epoch 1→2 persisted in `epoch_state` (TB-5). Stale-epoch rejoin refusal remains the external chaos family's scope (cited, never invoked by the deterministic suite — DCS-2 PASS).
- **Red-from-birth is ACTIVE on r3 bytes:** `prove_red.sh` exit 0 — demo A1 intact control PASS, A2 broken check flips verdict to FAIL, B tampered pin → GATE-0 FAIL, C dead node → 7/7 dynamic rows FAIL (output sha256 `0c2cb833c16434f6c6ef0f8573537ca5383e22b138bec3c667f10e9a35f318b5`). The suite fails correctly.
- **Authoring bytes untouched:** post-run `sha256sum -c qa/ACC-EHERMES-001/pins.txt` → 16/16 OK, 0 FAILED; pins.txt self-digest unchanged pre/post run. Results landed in session scratch (runner default), never beside the pinned bytes.

## 3. A|B battery — ledger state and cause

| Arm | Ledger rows | Expected | Cause |
|---|---|---|---|
| A (upstream v1.1.2) | **0** | 300 (100 items × R=3) | campaign never executed |
| B (eHermes) | **0** | 300 (100 items × R=3) | campaign never executed |

No `ledger/` directory exists in the repo; the battery has never run. Two measured causes:

1. **Corpus not frozen.** `corpus/` + `corpus/MANIFEST.json` absent. Protocol §6 places corpus authorship on the acceptance side; the build leg (t_c9fe8ef1) fired before the corpus existed (protocol committed pre-build, corpus not — sequencing gap recorded, not relitigated). Frozen corpus is a hard precondition of any arm run (§9 gate 2).
2. **Arm B has no prompt-execution path at the pinned build.** Measured at `29903fa` (== `5a35ebb` code bytes): `src/ehr_model.erl:27-28` — `chat/2` returns `{error, not_configured}` unconditionally; the model registry only supports register/list; `ehr_gateway` is a channel registry + status store with no ingress prompt path. Zero corpus items are executable on Arm B, so zero §4 ledger rows (tokens raw/prefill/reused, ttft_s, wall_s, graded accuracy) can be produced.

## 4. Verdict against pre-registered thresholds (§8)

| Metric | Threshold | Reading | Verdict |
|---|---|---|---|
| Completeness | 100% of (item, arm, repeat) rows present, joinable, chain intact | 0 of 600 rows; nothing joinable | **FAIL** |
| Accuracy | Arm B >= Arm A − 2 items/surface | not measurable (no rows) | not measured |
| Tokens median | Arm B <= 1.10x Arm A | not measurable | not measured |
| Wall median | Arm B <= 1.25x Arm A | not measurable | not measured |
| TTFT p95 | Arm B <= 1.50x Arm A | not measurable | not measured |
| Energy | report-only | not measured | n/a |

**Verdict: `INCONCLUSIVE`** — per §8, "any missing/unjoinable row → campaign is INCONCLUSIVE, not parity." The completeness threshold miss is **reported as a fail and is not waived by this seat**. Not `REGRESSION`: there are no measurements to regress against. Not `PARITY`: nothing was measured.

## 5. Parity scope

Full estate surface per the principal's ruling (Marcus, 2026-12-31, verbatim: "We want gateway, channels tools cron and kanban" / "Everything we are using today, we want to be able to use in the eHermes"): 9 surfaces — agent-core, gateway, channels, tools, cron, kanban, persistence-state, skills-runtime, cli-api — enumerated from `business-process/ops/service-map/map.yaml` (sha `b22db383…331e`), map governs at freeze time.

## 6. Follow-up graph (created by this card; the campaign is gated, not waived)

| Card | Seat | Role |
|---|---|---|
| `t_9bc937a1` | quality-engineer | Author + freeze the corpus (§6: 100 items, >=10/surface, manifest, quarantine list) |
| `t_151f4b78` | erlang-developer | Implement the Arm B prompt-execution path (measured prerequisite) |
| `t_417aef32` | erlang-developer | Execute the campaign (Arm A rows first; idle windows; R=3; ledger + manifest + artefacts committed) — parents: corpus + exec path |
| `t_5d8443e6` | quality-engineer | Certify the campaign by parent-run reproduction; issue the verdict — parent: campaign |

## 7. Signatures and posture

- **Quality-acceptance signature (additive, org:D-148):** quality-engineer@task/t_c6f03a76 signs the certification leg of this report only (suite 31/31 parent-run; battery INCONCLUSIVE with cause). The cell's **operational-acceptance signature is a distinct second signature**, never substituted by this one.
- Certification is by parent-run reproduction; builder-reported numbers were not accepted (D-058). No threshold miss is waived. This report does not close the receiving cell's work (D-058) — the root card t_462f8784 and the follow-up cards own closure.

## 8. Reproducibility

```
. /opt/data/erlang/env.sh
# disposable target node (mirrors test/contract_test.escript env):
#   erl -name acc_target@127.0.0.1 -setcookie nocookie -pz <repo>/ebin -s <boot> main -noshell
export ERL_FLAGS='-name acc_runner@127.0.0.1 -setcookie nocookie'
export EHERMES_NODE_URL=acc_target@127.0.0.1
bash qa/ACC-EHERMES-001/run_suite.sh        # expect PASS|0 FAIL / 0 SKIP of 31 rows, exit 0
bash qa/ACC-EHERMES-001/prove_red.sh        # expect exit 0, all demos flip
sha256sum -c qa/ACC-EHERMES-001/pins.txt    # expect 16/16 OK (authoring bytes untouched)
```

*End of r1. Amendments ride the quality lane: edit row with cause, re-issue at r2, fresh digest pin.*
