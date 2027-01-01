# Parity Verification Report — CHG-2026-1216-01 (PR-5/Q1) receipt-timeout fold — r1

**Doc id:** `PARITY-VERIFY-CHG-2026-1216-01-Q1-r1`
**Date:** 2027-01-01 (AEDT)
**Authored by:** release-manager@task/t_67809d9b (release lane; certification by parent-run reproduction, org:D-058 — builder-reported numbers not accepted)
**Governing protocol:** `docs/AB-PROTOCOL-2026-12-31-r1.md`, sha256 `c982da6c17a265a0ecc7019fa3293aa75c1b4a2a529ff4c28a045dc951524323` (cite-time sha measured by this seat on the clean checkout == the sha cited in `PARITY-VERIFY-CHG-2026-1217-02-r1.md` §1; run-time == cite-time)
**Comparison baseline (task-directed substitution):** the certified upstream behaviour spec `t_fa98aff8` `SPEC-CHG-2026-1216-01-Q1-receipt-timeout-ehemes.md`, sha256 `d9cb272a25fe734a590e91ed4ef0065561401846fb331073ed10e667e16b03c5` (workspace copy == attachment copy, measured byte-identical). Per task body: the protocol's comparison baseline is the certified spec, **not** a live upstream run. Recorded as §9.3 deviation-with-cause below — not a waiver.
**Verdict:** fold-level semantics **PARITY by independent reproduction** — every certified shape (R1–R8) reproduced live or proven byte-exact; **zero implementation-semantics failures**. The suite's 7 red cases are fully attributed to two suite-side defects + one suite config gap, rework routed (t_7791fd76 READY). Root promotion closure is NOT this seat's (D-058): downstream legs t_a8c3d866 + root t_8155a3fc own it, and observation O-2 below must be re-derived before root closure relies on the F-1 register.

---

## 1. Pins and citations (all measured at cite time by this seat, 2027-01-01T08:45–08:52Z)

| Item | Value | Verification at cite time |
|---|---|---|
| Tested commit (Arm B) | `0530afc08b5449672b4b1a11564cdc656ba5eb993a381acf90c856c3e1100743` | clean clone checkout `git rev-parse HEAD` == pin == main HEAD at test time (AB-PROTOCOL §3.2 tested-bytes rule; never current-main) |
| Guard suite | `GUARD-EHERMES-RECEIPT-TIMEOUT-QE-001`, `test/receipt_timeout_guard.escript` | sha256 `4a89cbcb06cb0a14cb6f53627b391f7bde602dcb2cee2b163ff11519c27645d7` — cite-time (t_c9c0a0ba authoring) == run-time (clean checkout) MATCH; size 29547 B |
| Protocol doc | `docs/AB-PROTOCOL-2026-12-31-r1.md` | sha256 `c982da6c…4323` == cite in `PARITY-VERIFY-CHG-2026-1217-02-r1.md` §1; run-time == cite-time |
| Certified spec (baseline) | `t_fa98aff8` workspace + attachment copies | sha256 `d9cb272a…16b03c5` both locations, byte-identical |
| Builder probe `probe_cap16.escript` | attachment t_851fee46 | sha256 `f4198724ca6fe1cf026a858dbedc0f3eb693060b3900253be793f579b45b85b5` == t_851fee46 metadata claim |
| Builder probe `probe_guard_ctx.escript` | attachment t_851fee46 | sha256 `b303eeb36b3b23a32c0cb6b9c0f20866baadf53994476e5cd999994a07e56662` == t_851fee46 metadata claim |
| This seat's probes | `rm_logger_probe.escript`, `rm_emission_probe.escript`, `rm_killswitch_probe.escript` (release-manager scratch) | authored by this seat for this run; bytes cited in §2 run record |
| Contract + infra guard escripts (harness controls) | `test/contract_test.escript` `3c349ef4…2ed`; `test/infra_exempt_guard.escript` `16405d46…a5b` | infra-guard sha == prior report citation (t_42aa5241 §1) MATCH |
| Accounting bytes (O-2 comparison) | `src/ehr_kanban_accounting.erl` @00a9571 | sha256 `7c2055e64e99629fba583352646a8700ec4e22616abe1d97bf5da8a1e3deb9a1` == prior report citation MATCH; `git diff 00a9571..0530afc -- src/ehr_kanban_accounting.erl` EMPTY |
| Corpus | `corpus/` + `corpus/MANIFEST.json` | 9/9 surface file digests MATCH manifest `files_sha256`; 100/100 per-item canonical-JSON digests MATCH `per_item_sha256` (scheme: sorted-keys compact JSON, UTF-8); surface counts all ≥ 10 (§6 minimum); quarantine list present in manifest |

**Digest pair (§9.6):** protocol, suite, corpus, builder probes, accounting and harness escripts — cite-time == run-time on every artefact. No bytes moved mid-build.

## 2. Reproduction run record (this seat, RUNDIR `/opt/data/profiles/release-manager/cache/scratch/rm-receipt-parity-20270101T084539Z`, clean clone at tested commit)

Environment per estate pin: `export LD_LIBRARY_PATH=` + `. /opt/data/erlang/env.sh` before any escript (OTP 29 pinned host build).

| Leg | Started (UTC) | Result | Log sha256 |
|---|---|---|---|
| `scripts/build.sh` | 08:45:39Z | rc=0; 44 beams; **zero warnings** (== builder claim, reproduced) | `ab47ec0e…a180a9a1` |
| `scripts/ci/check_no_python.sh` | 08:45:39–40Z | rc=0 "no interpreter-script artefacts in tree" | `9a5c48e8…07622b9a7` |
| `scripts/run_tests.sh` full battery | 08:45:41Z | contract **0 failures**; infra-exempt **0 failures** (V3d PASS — see O-2); receipt guard **7 failures**, G4 N-A, G7/G8 PASS (== builder-reported numbers, reproduced exactly) | `2edd1aa9…5c6cc3a43d5e` |
| receipt guard standalone run 1 | 08:45:59–08:46:06Z | 7 failures, same set as battery | `ba5f5a6f…4ede4ccc` |
| receipt guard standalone run 2 | 08:46:06–08:46:14Z | failure set **IDENTICAL** to run 1 (determinism; sorted-row digest `68942be5…62efd30f` equal both runs) | `8d5f571c…0231edea9` |
| infra-exempt guard @00a9571 ×2 (O-2 comparison) | 08:50:09–10Z | rc=0, 0 failures, V3d PASS 2/2 at byte-identical accounting+guard bytes | `e4262c2e…9733bf` / `a0f3ed5a…89edd6` |
| builder probe `probe_cap16` (re-run, sha-verified) | 08:47:06Z | ingest `{ok,…}` after retry; raw-side row `{call,false,true,true}`; guard-shape capture row `{unknown,<<"unknown">>}` | `7a4250ef…7bd2725424` |
| builder probe `probe_guard_ctx` (re-run, sha-verified) | 08:47:42Z | raw dump: S1 `warning_msg` format `"ehr_receipt_timeout: unanswered prompt receipt; will retry session=~s"` args `[<<"guard-p13">>]` level warning — **byte-exact**; slow/failed-span notice with full field map; span ring 2 spans, fields intact | `96f58d60…89a` |
| RM probe `rm_logger_probe` default vs all | 08:49:11Z | **default primary config delivers NO debug-level events to handlers**; `level=all` delivers them via `log/2` in measured order (Arg1=EventMap, Arg2=ConfigMap) | `c75481ec…be3e0` / `2a32570b…36` |
| RM probe `rm_emission_probe` (level all + measured arg order) | 08:49:38Z | G1-shape context: ingest `{ok}`; captured S1 warning text containing SIG_S1 prefix **byte-exact**; both S2 span DEBUG lines; slow/failed notice; span fields R7-conformant | `d7bee36f…690c5d` |
| RM probe `rm_killswitch_probe` | 08:50:56Z | **6/6 PASS**: ring grows when enabled; frozen on exact `"0"`; no span for suppressed session; resumes on unset; **`"00"` does NOT disable** (stricter than guard C9d; == upstream `!= "0"` semantics) | `ada691e1…2e3b93f705` |

## 3. Per-case attribution of the 7 suite reds (independent evidence, not builder report)

- **g1_retry_within_budget — behaviour PASS, signature blocked by F-S1.** Shape `{ok,_}` matched (the case's own first branch): R1 seam classification + R2 gate (1000+1000+2000=4000 < 4500) + fixed-slice retry + success all worked live. Only the S1 signature assertion failed → capture defect. S1 emission proven byte-exact by two independent probes (§2: `probe_guard_ctx` raw dump; `rm_emission_probe` formatted text).
- **g2_exhaustion_stop — behaviour PASS, signature blocked by F-S1.** Shape `{error,{receipt_authority_exhausted,Sid}}` matched (R3 terminal exhaustion, single-attempt chain per gate arithmetic B=3000: 1000+3000 ≥ 3000). Only S3 absent → capture defect. Boundedness counter assertion not reached (suite throw); source gate reads elapsed-since-first-start (`receipt_timeout_branch`), consistent.
- **g3_proven_loss_terminal — behaviour PASS, signature blocked by F-S1.** G3a stale-epoch fence regression pin executed and PASSED; G3b shape `{error,{proven_lease_loss,Sid}}` matched → R5-I1 proven-loss-first classification fired before the gate held (4000 < 8000). Only S4 absent → capture defect. Never-retried counter not reached (suite throw).
- **g5_unclassifiable_terminal — behaviour PASS, signature blocked by F-S1.** Shape `{error,{session_call_failed,_,_}}` matched → R3 fail-closed byte-for-byte preservation works. Only S5 absent → capture defect.
- **g6_generic_timeout_fails_closed — FAIL is suite arithmetic (F-S2), not implementation.** Source-verified chain: seam attempt timeout = `min(slice_ms, Budget)` = `min(1000, 8000)` = 1000 (guard pins slice 1000 for G1's arithmetic); suite blackhole provider timeout = 1200 > 1000 → the seam timeout ALWAYS preempts the provider timeout → exit matches R1 prompt-seam shape → receipt classification → retry chain exhausts per gate arithmetic (n·1000+3000 ≥ 8000 → n=5 attempts) → observed `{error,{receipt_authority_exhausted,<<"guard-g6">>}}` matches the formula exactly. The expected `{error,{header_read_failed,timeout}}` value-error path EXISTS in source (`receipt_attempt` passes `{error,R}` through unchanged, never retried) and is reachable only when provider timeout < slice. Suite-side fix required; **G10b shares the identical blackhole arithmetic defect** (unreachable in this run — g10 threw at g10a first).
- **g9_telemetry_ring_probe_killswitch — ring/fields PASS; S2 blocked by F-S1 + O-1.** Ring-presence and span-field checks (lines 324–330) executed and PASSED before the S2 signature throw; spans carry ts_ms integer / elapsed_s float / outcome / method / session_id / execution_id / error (R7-conformant, independently dumped by `probe_guard_ctx`). S2 absence has TWO suite-side causes: F-S1 arg swap AND O-1 (OTP-29 default primary config filters debug-level events before handler delivery — `rm_logger_probe` default vs all). Kill-switch, ring-bound and lag-probe assertions were not reached in-suite; kill-switch independently verified 6/6 by `rm_killswitch_probe` including exact-"0"-only strictness.
- **g10_signature_narrowness — g10a blocked by F-S1; g10b flagged (F-S2); g10c–e unreachable.** Identical retry context to g1; S1 emission byte-exact-proven. Suite throws at first failed expect, so (b)–(e) never ran; (b) carries the same blackhole arithmetic defect as g6 and must be fixed together.

**Green baselines reproduced:** g7_success_noop (success path untouched: single model request, status stamp, persistence), g8_predicate_table (exact-marker true/false table incl. lock-text and floor-refusal non-conflation), G3a fence pin, contract_test full set (incl. `fail_closed_refusal`, `epoch_fence`, `uuidv7`, `rc_replay` flips=13), infra-exempt 11/11.

**Source-level byte verification (R8):** S1/S3/S4/S5 format strings in `ehr_gateway.erl` match the spec R8 signature bytes exactly; S2 token family emitted via `logger:debug/2` unconditionally per span in `ehr_receipt_telemetry.erl` (error_logger:debug_msg UNDEF on this build — measured drift handled); seam classification binds `{timeout,{gen_server,call,[Pid,{prompt,…},T]}}` + `{normal,…}` answered-shape to the prompt target Pid only (R1 narrowness); `{error,R}` passthrough unchanged (I3).

## 4. AB-PROTOCOL per-clause pass/fail (explicit, per task acceptance)

| Clause | Verdict | Evidence / cause |
|---|---|---|
| §3.2 Arm B pin rule (tested bytes, never current-main) | **PASS** | clean checkout HEAD == `0530afc…`; worktree clean; docs-only commit after testing leaves `src/ test/ scripts/` diff empty (verified §5 commit step) |
| §9.1 protocol committed + dated before go-live, digest pinned | **PASS** | doc committed; cite-time sha == prior report citation == run-time measured |
| §9.2 frozen corpus committed + manifest digests + quarantine | **PASS** (digest level) | 9/9 surface files + 100/100 per-item canonical-JSON digests MATCH; all 9 surfaces ≥ 10 items; quarantine list present. Campaign execution itself out of fold scope |
| §9.3 Arm A baseline rows committed before Arm B treatment claim | **DEVIATION-BY-TASK-INSTRUCTION** | task body directs the certified spec (t_fa98aff8, D1–D12 re-verified by execution at authoring) as comparison baseline instead of a live upstream run; no campaign ledger rows exist for this fold. Recorded with cause; NOT waived — fold-level certification proceeds by reproduction against the pinned suite + certified spec (§8/§9.8) |
| §9.4 ledger completeness + digest chain | **N/A with cause** | no new campaign rows written by this fold lane; `ledger/EHAB-2026-12-31-r1` untouched |
| §9.5 pre-registered thresholds per surface, miss reported never waived | **N/A with cause** (fold level) | campaign metrics (tokens/wall/TTFT/energy) not measured in this lane. Fold-level verdict vocabulary applied in §6: PARITY for semantics; no implementation failure waived; suite defects raised as rework |
| §9.6 digest-pair check at certify time (protocol, corpus, suite) | **PASS** | §1 table: every artefact cite-time == run-time; builder probe shas == attachment bytes; accounting + harness escript shas == prior report citations |
| §9.7 no-Python gate + fail-closed write behaviour exercised in the run | **PASS** | `check_no_python` rc=0 on tested tree; contract_test `fail_closed_refusal` PASS live; epoch fence exercised (contract_test `epoch_fence` + guard G3a fence assertion executed, passed) |
| §9.8 independent reproduction by certifying seat; quality-acceptance additive (D-148) | **PASS (reproduction leg)** | all builder numbers re-run from clean checkout, not accepted on report; 2 builder probes re-run after sha verification + 3 RM probes authored by this seat. Closure boundary: certification verdict closes downstream (t_a8c3d866), root promotion owned elsewhere (D-058) — this seat signs evidence only |

## 5. Divergence and observation register

- **F-S1 (suite defect → rework t_7791fd76, READY):** OTP-29 dispatch to the runtime-loaded capture handler delivers `log/2` as `(EventMap, ConfigMap)`; the suite's extraction reads `level`/`msg` from the ConfigMap argument → only `{unknown,<<"unknown">>}` rows → every signature assertion (G1/G2/G3/G5/G9/G10a) unsatisfiable. Independently reproduced on this seat's clean checkout (`probe_cap16` raw-side `{call,false,true,true}`; `rm_logger_probe` mode=all shows the raw order). Emissions proven byte-exact in identical context — the implementation is not the failure.
- **F-S2 (suite defect → rework t_7791fd76, READY):** G6 arithmetic — provider timeout 1200 > seam `min(S,B)`=1000 → seam timeout preempts → observed exhausted shape matches gate arithmetic exactly. **Supplementary from this reproduction:** (a) G10b carries the identical blackhole arithmetic defect — fix both together; (b) the expected `{header_read_failed,timeout}` value-error passthrough path is source-verified reachable when provider timeout < slice (e.g. 800 ms) — supports the card's fix direction.
- **O-1 (suite config gap → supplementary to F-S1 fix):** S2 span DEBUG is emitted via `logger:debug/2` (source-verified, unconditional per span); under the guard's default primary logger config, debug-level events are **not delivered to handlers at all** (`rm_logger_probe` default vs all). The suite fix must raise the primary level (`logger:set_primary_config(level, all)`) in addition to correcting argument order, or the S2 assertion stays unsatisfiable.
- **O-2 (inter-seat observation → quality-engineer lane re-derivation; NON-blocking for this fold):** infra-exempt V3d — prior report (`PARITY-VERIFY-CHG-2026-1217-02-r1` §3, runs 07:44–07:46Z at tested commit `00a9571`) recorded V3d FAIL 4/4; this seat's reproduction at byte-identical accounting (`7c2055e6…` == prior citation; diff empty across `00a9571..0530afc`) and identical guard escript bytes (`16405d46…`) yields **PASS 2/2, rc=0** (08:50:09–10Z), and PASS in the battery at `0530afc`. No code difference explains the flip. Hypotheses: fixture timing/environment flakiness, or prior-run context (shared dirty worktree per rex sequencing comments). The prior report claimed 4/4 determinism; the discrepancy is unreconciled at this seat — **recorded, not smoothed over**. Root promotion (t_8155a3fc) should not rely on the F-1 divergence register before the QE lane re-derives V3d.
- **Seam-mapping divergence note (spec record, change-manager lane):** whenever provider timeout ≥ seam slice, upstream C6's provider-value-error vs receipt-seam-timeout distinction collapses in eHermes because the prompt seam wraps the whole turn (source-verified: classification binds seam exit shape + target Pid only). Already flagged in t_7791fd76 body; confirmed here for the spec r2 record.

## 6. Verdict and signatures

- **Fold-level semantics: PARITY by independent reproduction.** R1 classification (G8 table green + seam binding source-verified), R2 gate arithmetic (G1 retry-success + G2 exhausted shape + G6 observed shape matching the formula), R3 retryable-vs-terminal split (all four shapes matched live), R4 fixed-slice discipline (source: no backoff/jitter; gate reads elapsed), R5-I1 proven-loss-first (G3 shape + source ordering), R6 wrapper contract (span order per attempt in emission probe), R7 telemetry (ring fields + kill-switch 6/6 incl. exact-"0"-only strictness), R8 signatures (S1/S2 byte-exact proven; S3/S4/S5 source strings byte-exact vs R8; emission capture blocked by suite defects, not implementation).
- **No implementation-semantics failure was reproduced.** The 7 suite reds are 100% attributed to suite-side defects F-S1/F-S2 + config gap O-1, with independent probe evidence — rework routed to t_7791fd76 (quality-engineer, READY), supplementary context filed as card comments.
- **Promotion gate for root t_8155a3fc:** suite fix (t_7791fd76) → re-run battery green against the re-pinned suite sha → downstream D-058 certification (t_a8c3d866) → O-2 re-derivation before root closure relies on the F-1 register. This seat closes nothing downstream (D-058/D-074).
- release-manager@task/t_67809d9b signs this verification report (release lane). Certification is by parent-run reproduction; builder numbers were re-run, not accepted. No threshold miss is waived by this seat.

## 7. Reproducibility

```bash
# pins before any run:
sha256sum test/receipt_timeout_guard.escript        # expect 4a89cbcb...45d7
sha256sum docs/AB-PROTOCOL-2026-12-31-r1.md        # expect c982da6c...4323
git -C /opt/data/repo/eHermes rev-parse HEAD       # tested commit 0530afc... (at test time)
# battery from clean checkout at the tested commit:
sh scripts/build.sh && sh scripts/ci/check_no_python.sh && sh scripts/run_tests.sh
# expect: build 44 beams zero warnings; no_python ok; contract 0 failures;
# infra-exempt 0 failures; receipt guard 7 failures (F-S1 x6 + F-S2 G6), G4 N-A
# supplementary probes (release-manager scratch, 24h prune — attached to t_67809d9b):
escript rm_emission_probe.escript <repo> <fresh-dir>    # expect S1+S2 byte-exact, 6/6-equivalent
escript rm_killswitch_probe.escript <repo> <fresh-dir> # expect ALL PASS incl. "00" strictness
```

*End of r1. Amendments ride the quality lane: edit row with cause, re-issue at r2, fresh digest pin.*