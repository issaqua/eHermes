# Parity Verification Report — CHG-2026-1217-02 dispatch-side infra-failure exemption fold — r1

**Doc id:** `PARITY-VERIFY-CHG-2026-1217-02-r1`
**Date:** 2027-01-01 (AEDT)
**Authored by:** release-manager@task/t_42aa5241 (release lane; certification by parent-run reproduction, org:D-058 — builder-reported numbers not accepted)
**Governing protocol:** `docs/AB-PROTOCOL-2026-12-31-r1.md` @ commit `843b6ac3c7189db5b98534b9a91db86cf23434e80fd4bc463b273471d3385539`, sha256 `c982da6c17a265a0ecc7019fa3293aa75c1b4a2a529ff4c28a045dc951524323` (cite-time sha measured by this seat == the sha cited in `AB-PARITY-REPORT-2026-12-31-r1.md`; run-time == cite-time)
**Verdict:** 4 of 5 task clauses **PASS** by independent reproduction; clause 5 (guard-unchanged family) **FAIL** via divergence **F-1**, raised as an **ABORT TRIGGER** — not waived, not smoothed. Promotion gate: **BLOCKED** on F-1 (fix lane or explicit principal-level acceptance).

---

## 1. Pins and citations (all measured at cite time by this seat, 2027-01-01T07:40–07:46Z)

| Item | Value | Verification at cite time |
|---|---|---|
| Acceptance suite | `ACC-EHERMES-INFRA-EXEMPT-QE-001` r1, escript battery | sha256 `bedb552314992d2cc706d575711b2dfcdb2d336555dfd1758edf81b62a41528a` — workspace copy == attachment copy (t_9cf85c59) == pins.txt pin |
| QE canonical runner | `run_battery.sh` | sha256 `5d47e06cbf152ac5a8fffca71b4e493933dbb06a0bb3f84e19bae8c4edfa18fb` == pins.txt |
| This seat's reproduction runner | `run_parity_rm.sh` (workspace `guard-battery-qe/`) | sha256 `aab4a8592598aa29c7a7e623f35275188aaf7eb8eca40955582c9a0304ffb4fb`; behaviour-identical adaptation (same suite bytes, same modes, fresh compile per run; run dir under release-manager scratch; per-run UTC timestamps added) |
| Certified upstream guard suite | `test_infra_exempt_guard.py` | sha256 `0844613fb7d4eb7cdd2c0766bec1ddd7f18889b4f0197b9cc54c1d8b85054677` — 4 on-disk copies measured byte-identical (t_06b577e2 workspace+attachment, t_0f795a2e ×2) |
| Upstream authoritative dispatch bytes | `/opt/hermes/hermes_cli/kanban_db_dispatch.py` | sha256 `a6a29f18e22626f21af1cc7bffd5c7a7b386af135e7a4a24e2b49b5617765b0b` == mapping doc + fix-card citation |
| Arm B repo HEAD | `issaqua/eHermes` main `1f04850727f3c6b5c3d5dd3105e51cc6c43069fab39a381c5d2f4899568adae0` | measured pre-run |
| Tested commit | `00a9571d57c5a9e14c5be4bb81b07dccedb220520e22090344b904c420feb799` | `git diff 00a9571..HEAD -- src/ test/` EMPTY ⇒ tested bytes == certified fold commit (AB-PROTOCOL §3 tested-bytes rule, never current-main) |
| Builder in-tree guard escript | `test/infra_exempt_guard.escript` | sha256 `16405d46303ecaf4accd2e7cc4cb6c41de1880602e3857680bce98ca50f46a5b` (used only for the clause-2 dedupe reproduction, §3) |
| Fold source modules | `ehr_kanban_accounting.erl` `7c2055e6…e3deb9a1`-adjacent set: accounting `7c2055e64e99629fba583352646a8700ec4e22616abe1d97bf5da8a1e3deb9a1`, config `b46d125abc0f0ffd5de47300157825138594e0b4877c2a3cfcf553515ff9f5b6`, kanban `a380d57176cd235e6a85c8d9b0fca44050bd9dc721196b68d4193bb32b415c68`, dispatch `0d0a62720ebedb14fba974b25fd128db6f15f7b27c0db1f819395c59ddea5ee1` | measured at cite time |

**Digest pair (org:D-146 cite-time vs run-time):** suite authoring sha BEFORE runs == AFTER runs == `SUITE-RUNTIME-SHA256` emitted identically in all four run logs (`bedb5523…1528a`, SHA-256 atom verified on host by the QE seat). Suite bytes untouched by the runs (cmp MATCH). **Cite-time == run-time == self-digest: intact.**

## 2. Run record (this seat's reproduction, RUNDIR `/opt/data/profiles/release-manager/cache/scratch/rm-parity-run-20270101T074433Z-3460518`)

Fresh compile of repo `src/*.erl` per run: 42 beams, erlc rc=0. Disposable node per run (mnesia + mirror under the run dir).

| Run | Mode | Exp set | Started (UTC) | Finished (UTC) | Pinned result | Exit |
|---|---|---|---|---|---|---|
| RM-R1-red-prove | prechange (`HERMES_KANBAN_INFRA_EXEMPT=0`) | proposed (19) | 2027-01-01T07:44:33Z | 2027-01-01T07:44:34Z | **9/19** | 1 |
| RM-R2-base-parity | prechange (=0) | base (14) | 2027-01-01T07:44:34Z | 2027-01-01T07:44:34Z | **13/14** | 1 |
| RM-R3-green | folded (default, env absent) | proposed (19) | 2027-01-01T07:44:34Z | 2027-01-01T07:44:35Z | **18/19** | 1 |
| RM-R4-control | folded (default) | base (14) | 2027-01-01T07:44:35Z | 2027-01-01T07:44:35Z | **8/14** | 1 |

FAIL row sets (from this seat's logs): R1 = V1-c1, V1-c4, V1-c5, V2-c1, V2-c2, V2-c3, V2-c4, V2-c5, V3d, V5 (10); R2 = V3d (1); R3 = V3d (1); R4 = V1b-c1, V1b-c2, V2b-c1, V2b-c2, V3d, V5b (6). Supplementary row SUP-2 (kill-switch flip-back, excluded from pinned counts) PASSed in all four modes.

**Cross-check against the QE canonical batch (t_9cf85c59, RUNDIR qe-guard-run-uiVJze):** counts and FAIL-row sets identical (9/19, 13/14, 18/19, 8/14). This reproduction confirms the author's batch byte-for-byte in behaviour; no divergence between seats.

**Prove-red discipline (role-practice):** R1 is the deliberately-broken input — proposed expectations against pre-change accounting flip every exemption-dependent row red. R4 is the not-stuck-green control — base expectations correctly fail against the folded build (exemption active). R2 vs R3 differ only by the exemption rows flipping.

**Log digests (sha256):** RM-R1 `5f5d627ee138872f09f5626f0d17d856b01167becbd43514b14be1f2be04d46e`, RM-R2 `bcda57ac9c0b830b52e849490e1b1a8f4cb6c223972260acbdce780cb696488a`, RM-R3 `7b9e569c368c389f17628579ea4805b88282d965505719ac5d7b33c69eebaf38`, RM-R4 `c9d6ca031a179ad8c315571f315db700a494547cc87f8a43a120f50dc3546d89`; builder-escript repro `61ac9ab6b2d9d83078c8c8370c738014c585e68ddfb877cebac58851d6122d4f`. All attached to kanban card t_42aa5241.

## 3. Per-clause evidence (task body clauses 1–5)

**Clause 1 — exempt requeue leaves the failure counter untouched, breaker never trips: PASS.**
RM-R3 rows V1-c1 (counted-crashed events == 0), V1-c2 (card status `todo`, retryable), V1-c3 (no gave_up events), V1-c4 (crashed event stamped infrastructure==true + infra_signature + infra_ordinal==1), V1-c5 (run stamped outcome==crashed, infrastructure==true) — all green. RM-R1 flips V1-c1/c4/c5 red under the kill-switch ⇒ the exemption branch carries the semantics, not incidental accounting. The exempt branch writes no gave_up by construction (accounting `exempt_or_cap/8`), so the breaker cannot trip on exempt deaths.

**Clause 2 — cap-2 sticky block on 3rd same-signature death, exactly one counted hit, one infra_cap_escalation event, one idempotency-keyed incidents-board ticket across repeated retries: PASS (pinned set) + reproduced dedupe.**
RM-R3 rows: V2-c1 (deaths 1–2 exempt, counter untouched, card todo, no gave_up), V2-c2 (death 3: gave_up sticky==true, payload infra_cap_exceeded==true, effective_limit==2, status blocked), V2-c3 (counted crashed events == 1 — exactly one hit), V2-c4 (infra_cap_escalation events == 1), V2-c5 (incidents-board cards == 1, assignee `incident-manager`). RM-R1 flips all five V2 rows red under pre-change accounting ⇒ cap/escalation semantics are fold-carried.
*Repeated-retries idempotency:* the pinned 19-check set does not cover the 4th-death window dedupe (mapping doc t_9cf85c59 Sec.1 note — r2 candidate, not silently promoted). This seat reproduced it independently: builder in-tree escript `v2_cap_sticky_escalation` asserts a 4th death in the same 60-min window mints no duplicate gave_up / escalation / incidents card (claims-row idempotency key `infra-requeue-cap-<card>-<window>`, accounting lines 126–160). Fresh-compile run 2027-01-01T07:44:59Z→07:45:00Z, exit 0, 9/9 PASS. **Caveat (carried from t_9cf85c59 Sec.3 secondary observation):** that escript's v3a row expects `{counted, retryable}` for protocol violations — F-1-blind — so its 9/9 is not evidence against F-1 and was not counted as such.

**Clause 3 — infrastructure_cooldown spacing honoured: PASS.**
RM-R3 V5: `respawn_guard` == `{defer, Ms>0}` after an exempt infra death (guard defers within cooldown_ms == 300000 == upstream `DEFAULT_RATE_LIMIT_COOLDOWN_SECONDS` 300 × 1000; app-env override read at decision time, `ehr_kanban_config:cooldown_ms/0`). RM-R1 V5 flips red under pre-change accounting (guard == ok — no infrastructure stamp ⇒ no defer). RM-R4 V5b fails as designed: the base expectation (no cooldown pre-change) correctly does not hold against the folded build — the control behaves.

**Clause 4 — `HERMES_KANBAN_INFRA_EXEMPT=0` restores pre-change accounting with no redeploy: PASS.**
RM-R2 reproduces pre-change accounting 13/14 under =0 (sole failure V3d is mode-independent and predates the exemption — §4). SUP-2 flip-back within the SAME node session (off ⇒ counted, on ⇒ exempt_requeue ordinal 1) PASSed in all four modes — no redeploy between flips. Source-verified: `ehr_kanban_config:infra_exempt_enabled/0` reads `os:getenv` at EVERY decision point; only exact `"0"` disables (module digest `b46d125a…`); the battery sets/unsets the env in-session via `os:putenv`/`os:unsetenv` with Prev restore.

**Clause 5 — non-matching deaths count exactly as before: FAIL (abort trigger F-1).**
Guards-unchanged family: base-parity rows V1b-c1/c2/c3, V2b-c1/c2 and V3a/V3b/V3c/V3e all PASS under BOTH modes (V3 rows declare identical expectations in base and proposed variants; RM-R2's sole failure and RM-R3's sole failure are both V3d). **V3d fails in all four runs** — mode-independent, because the gap sits in `default_branch`, not the exemption branch. Certified expectation (upstream V3d lines 341–358, identical both variants, upstream base 14/14 today): a protocol-violation death below its bounded violation-only budget must NOT consume the unified counter (cf==0) and the card stays retryable. eHermes `default_branch/7` has no protocol_violation branch ⇒ the death falls through to `generic_count/5` against GENERIC_LIMIT 2. Live path carries the same gap: `ehr_kanban.erl:166` sets `protocol_violation` from `death_flags(Text)` and passes it to `record/2`. Protocol-violation deaths are non-matching for exemption (classify==none, correct) — clause 5's "count exactly as before" therefore fails on this class: upstream counts them on the violation-streak budget, eHermes counts them on the unified breaker.

## 4. Divergence register — abort triggers

**F-1 (ABORT TRIGGER, promotion-blocking).** Mode-independent divergence on the default counting path, as detailed in clause 5. Spec basis: CHG-2026-1217-02 Sec.2 guards line ("protocol violations (bounded violation budget)") + ADR-0007 M5 ("count as today" — today IS the violation-streak path, machine-checked by upstream V3d passing base 14/14). Route per ADR-0007 Sec.7: change request card **t_0072e146** (erlang-developer) — **status READY at cite time, not landed** (tested bytes still fold commit 00a9571). Re-certification path: suite bytes stay pinned (no re-pin — the suite is correct); after the fix lands, re-run R2 (expect 14/14) and R3 (expect 19/19) against the new tested commit with a fresh digest pair; parity doc row update by superseding number, never in-place edit. **Per this card's acceptance criteria: raised as an abort trigger, not smoothed over. Root promotion (t_8858328e) must not proceed past F-1 without the fix lane landing or an explicit principal-level acceptance of the deviation.**

**O-1 (non-blocking, carried from t_9cf85c59 Sec.4).** Systemic-fingerprint window difference: upstream counts per tick batch; eHermes `fp_count/2` scans all-time card history. Not covered by the certified case set; no verdict impact on this fold. Routed with the F-1 change-request context for the owner seat; r2 battery-extension candidate, not a separate verdict.

## 5. Verdict and signatures

- **Per-clause:** 1 PASS · 2 PASS · 3 PASS · 4 PASS · 5 FAIL (F-1).
- **Overall:** the folded dispatch passes every certified exemption semantic by independent reproduction, and pre-change accounting is reproduced under the kill-switch with no redeploy, except the mode-independent F-1 on the default counting path. **Promotion gate: BLOCKED on F-1.**
- release-manager@task/t_42aa5241 signs this verification report (release lane). D-058: this seat does not close root promotion — t_8858328e owns closure; re-certification after the fix lands is the quality-engineer lane (t_9cf85c59 lineage). No threshold miss is waived by this seat.
- Certification is by parent-run reproduction; the builder's 9/9 and the QE's batch were both re-run by this seat, not accepted on report.

## 6. Reproducibility

```bash
# suite bytes pinned at authoring; verify before any run:
sha256sum guard-battery-qe/ehr_infra_exempt_battery.escript   # expect bedb5523...1528a
git -C /opt/data/repo/eHermes diff --stat 00a9571..HEAD -- src/ test/   # expect empty
bash guard-battery-qe/run_parity_rm.sh   # 4 modes; expect 9/19, 13/14, 18/19, 8/14; sole recurring FAIL V3d (F-1)
```

## 7. Re-certification at tested commit 07459bf8 (quality-engineer t_b3f0e3db, 2027-01-01)

**Trigger / tested bytes:** F-1 fix landed on `fix/f1-violation-streak` @ `07459bf8` (parent `0ed6c49` == origin main; merge-base verified — branch carries zero foreign-lane commits; doc commit `783023a` docs-only). Certification ran in an isolated detached worktree at the tested commit; the shared worktree HEAD (`0530afc`, carrying unpushed foreign lanes `510da1c` + `0530afc`) was deliberately NOT compiled.

**Bytes hygiene:** fix commit pathspec-audited — touches exactly `src/ehr_kanban.erl` (account_death `violation_retryable` branch), `src/ehr_kanban_accounting.erl` (violation_branch + violation_streak/1 + streak_walk + PROTOCOL_VIOLATION_LIMIT 3 / SCAN_LIMIT 50 measured from upstream base bytes lines 937/940), and `test/infra_exempt_guard.escript` (builder in-tree guard label parity — builder pre-test, not the pinned suite). `git diff 00a9571..07459bf8 -- src/ test/` confined to these 3 files; no ehr_receipt_*/response_contract drift. The derived `ehermes.app` resource excludes exactly the two foreign receipt-lane modules; all 24 registered modules have tested-commit beams.

**Pins re-verified at cite time (2027-01-01T08:47Z):** patch `19a76d2d…9b0b` (2 identical copies), proposed variant `5fb35a85…6719`, base==live-install `a6a29f18…5b0b` (3 identical bytes: patch/base, applycheck, /opt/hermes live install), certified guard suite `0844613f…677` (2 identical copies). Suite pin `bedb5523…1528a`: cite-time == run-time == SUITE-RUNTIME-SHA256 in all four logs; original attachment bytes after runs == pin (authoring lane untouched). No re-pin — suite bytes are correct; the fix supersedes the divergence, not the suite.

**Battery results (canonical run 2027-01-01T08:48:33Z → 08:48:36Z, fresh compile erlc rc=0, 42 beams):**

| Run | mode/exp | Result at 07459bf8 | At 00a9571 (§3) | Gate |
|---|---|---|---|---|
| R1 red-prove | prechange/proposed | 10/19 exit 1 | 9/19 exit 1 | not-stuck-green ✓ |
| R2 base-parity | prechange/base | **14/14 exit 0** | 13/14 exit 1 | card gate ✓ |
| R3 green | folded/proposed | **19/19 exit 0** | 18/19 exit 1 | card gate ✓ |
| R4 control | folded/base | 9/14 exit 1 | 8/14 exit 1 | not-stuck-green ✓ |

V3d flipped to PASS in all four modes (got `{[],todo}`) — the certified violation-only streak budget now holds. R1 failure set = 9 exemption-dependent rows only (V1-c1/c4/c5, V2-c1..c5, V5); R4 failure set = 5 exemption-dependent rows (V1b-c1/c2, V2b-c1/c2, V5b); V3d in neither. Counts match the builder discipline runs exactly (r1 10/19, r4 9/14). Exactly one row flips between 00a9571 and 07459bf8 across all four modes — **zero regressions**: every previously-passing row stays PASS.

**Clause-verdict supersession (§4/§5):** clause 5 (non-matching deaths count exactly as before) **FAIL → PASS** at tested commit 07459bf8: protocol-violation deaths now ride the certified violation-only streak budget (limit 3, measured from upstream base bytes line 937), unified counter untouched below budget, card stays retryable — upstream V3d expectation reproduced. Clauses 1–4 remain PASS (all exemption rows green at R3 19/19; kill-switch + cooldown rows green at R2/R4 as before). **Promotion gate: BLOCKED on F-1 (§5) → CLEARED on battery evidence at 07459bf8.** Root closure remains with the orchestrator/principal lane per D-058 — this section signs verification evidence only, additive to the release-manager r1 signature (D-148 two-signature handover).

**Dialyzer gate — NOT RUNNABLE on host today (evidence recorded, NOT claimed passed):** the active OTP prefix `/opt/data/erlang/otp/usr/lib/erlang` carries no dialyzer (no `bin/dialyzer`, no `lib/dialyzer` application; the deb set `/opt/data/erlang/debs` contains no erlang-dialyzer package; no otp-extra checkout, no core.plt, no repo plt/ dir found in scope). The builder-documented harness failures (beam.smp erl-style flag rejection, dialyzer_cl:start/0 missing, dialyzer_options function_clause across every CLI form) are consistent with tool absence / host drift; the parity run's 2026-12-31 build.log success predates the drift. **No dialyzer-clean claim is made for 07459bf8.** Substitutes recorded: erlc rc=0 with zero warnings on the changed surface (2 pre-existing behaviour warnings in ehr_job_prompt.erl / ehr_model.erl — outside the diff); manual typespec-consistency check (death_outcome() extended with `{violation_retryable, pos_integer()}`; record/2 spec unchanged; violation_streak/1 spec present; all call-site arities match definitions). Options for the orchestrator/principal lane: restore the harness as a separate card, or record explicit acceptance of battery-only gate evidence.

**Reproducibility:**

```bash
# canonical runner mirrors pinned run_battery.sh (sha 5d47e06c…18fb); path substitutions recorded in its header:
#   REPO -> detached worktree at 07459bf8; BATTERY -> fresh copy of the pinned attachment bytes
# first attempt 08:47:21Z failed harness setup (worktree has no committed ebin/ -> ehermes.app absent);
#   make_app.py derives the app resource from tested-commit beams (foreign modules excluded); canonical run follows.
bash /opt/data/profiles/quality-engineer/cache/scratch/qe-recert-20270101T084820Z/recert_runner.sh
# expect: R1 10/19 exit1, R2 14/14 exit0, R3 19/19 exit0 (V3d PASS), R4 9/14 exit1; digest pair MATCH
```

quality-engineer@task/t_b3f0e3db signs this re-certification row (2027-01-01T08:55Z). F-1 change-request lineage: t_0072e146 (landed @ 07459bf8) → this row supersedes the §4 abort trigger by new number; existing rows untouched per ADR-0007 §7.

*End of r1. Amendments ride the quality lane: edit row with cause, re-issue at r2, fresh digest pin.*