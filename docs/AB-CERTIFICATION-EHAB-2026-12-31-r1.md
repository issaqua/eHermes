# A|B Campaign Certification — EHAB-2026-12-31-r1 run-001 — r1

**Doc id:** `AB-CERTIFICATION-EHAB-2026-12-31-r1-r1`
**Certifying seat:** quality-engineer@task/t_5d8443e6 (acceptance side; D-058 independent of builders)
**Date:** 2027-01-01 (AEDT)
**Governing spec:** AB-PROTOCOL-2026-12-31-r1 (docs/AB-PROTOCOL-2026-12-31-r1.md, sha256 c982da6c17a265a0ecc7019fa3293aa75c1b4a2a529ff4c28a045dc951524323)
**Campaign:** EHAB-2026-12-31-r1, run-001, committed at eHermes@826a096 (rows-001.jsonl 600 rows, MANIFEST.json, artefacts)

## VERDICT: REGRESSION

**Cause (pre-registered thresholds, protocol section 8; miss reported as fail, never waived):**
the accuracy band "Arm B >= Arm A - 2 items per surface" is MISSED on 2 of 9 parity surfaces:

- `agent-core`: Arm B 21 pass vs Arm A 28 pass (band >= 26; miss by 5)
- `tools`: Arm B 33 pass vs Arm A 38 pass (band >= 36; miss by 3)

The section-8 accuracy falsifier ("Arm B pass count below band on any surface -> the parity claim
is falsified for that surface") fires on both surfaces. All other pre-registered thresholds are
met with margin (below). Verdict vocabulary applied per protocol section 8; completeness holds,
so this is not INCONCLUSIVE.

## Reproduction scope (D-058: builder-reported numbers never accepted)

Every number in this record was recomputed by the certifying seat from committed bytes
(ledger rows, raw artefacts, frozen corpus, protocol doc) — an independent implementation of the
section-4 row rules, section-6 corpus grader specs, and section-8 analysis. The builder's
row_facts (accuracy_pass A=225 / B=207) happen to agree with the independent recomputation;
that agreement is reproduction, not adoption. Grading is fully deterministic (exact_match /
int_eq / set_eq / contains / regex + rule-based semantic rubric: word cap + >=2 distinctive
citations); no LLM judge participates in grading (A-129 consideration noted for the receiving
cell: seat-independence per D-058 is the control here; a different-model-family re-check, if
the cell wants one, is a cell act, not a waiver).

## 1. Digest-pair check at certify time (protocol section 9.6) — PASS

| Byte set | Cite-time sha256 | Run-time sha256 | Result |
|---|---|---|---|
| protocol doc | c982da6c...51524323 (t_15438f4c) | c982da6c...51524323 | OK |
| corpus MANIFEST.json | b22846ec...72a7b99b9 (t_9bc937a1) | b22846ec...72a7b99b9 | OK |
| suite pins.txt (ACC-EHERMES-001 r3) | 90955e6f...93802 (t_fdf417fb/t_c6f03a76) | 90955e6f...93802 | OK; suite bytes 16/16 sha256sum -c OK |
| grader lib (campaign_lib.py) | 71c6efba...2eaeb22 (manifest grader_digest) | 71c6efba...2eaeb22 | OK (unchanged since run) |
| campaign MANIFEST.json | 04b58434...1af0af1428dc4 (t_417aef32) | 04b58434...1af0af1428dc4 | OK |
| rows-001.jsonl | 97e7979b...35f5d523 (manifest rows_file_sha256) | 97e7979b...35f5d523 | OK |
| artefacts (arm-a-raw, arm-b-raw, run-summary, prechecks) | per manifest artefacts block | all match | OK |

No quality-lane edit rows needed; no bytes moved mid-build. Push state: ls-remote origin main
== 826a09601f71ed340f5a626bb614a1a8394ef0081afaeec40e034e712b24b97f == local HEAD at certify time.

Suite leg status: ACC-EHERMES-001 r3 parent-run 31/31 PASS (t_c6f03a76, results sha256
d31114ddd3c98c0c8c5b5f5eb008ef226b189c53f437167bbd41586dad01dc2d); suite bytes verified
unchanged at certify time (pins.txt == cite; 16/16 OK).

## 2. Completeness row (section 8) — PASS

- 600/600 rows present (Arm A 300, Arm B 300); 300/300 unique join keys
  (campaign_id, corpus_item_id, repeat_index), every key joined with both arms; repeats {0,1,2}
  per (item, arm); all 100 corpus items covered; per-row task_class/act_id match the frozen corpus.
- Hash chain intact 600/600: row_sha256 recomputed from canonical-JSON row content (sorted keys,
  compact separators, row excluding row_sha256), prev_row_sha256 chain from genesis; head
  75285b478fcce82c2fe53841f78ce487fc60c1fd3996f2e66ecdf8e0b2908719 == manifest.
- All section-4 required fields present on all 600 rows; no negative wall_s / ttft_s
  (no INVALIDATED rows); admitted_at monotonic along the chain; energy_kwh_delta monotonic
  (total_increasing counter); queue_depth_at_admission present on every row (TTFT falsifier
  satisfiable).
- Corpus integrity: 100/100 per-item canonical sha256 recomputed == manifest per_item_sha256;
  surface counts >= 10 each (agent-core 11, channels 11, cli-api 10, cron 13, gateway 10,
  kanban 10, persistence-state 10, skills-runtime 10, tools 15) == manifest surface_counts.
- Interleave order reproduced from the recorded seed: derive_seed(EHAB-2026-12-31-r1, run-001)
  = 10283087655432328115 == manifest interleave seed; strict A->B per (item, repeat) in seed
  order matches the ledger row sequence exactly.

## 3. Independent re-grade — 600/600 match

Recorded content in the committed raw artefacts re-graded against the frozen corpus grader
specs: accuracy_result matches on 600/600 rows; grader_detail matches (semantic rows verified on
cap/words/cited). The 3 disclosed Arm A error rows (KB-07 r2, PS-06 r0, SR-08 r1; outcome=error,
completed=false under max_iterations=2) are kept, graded on recorded content, and match the
manifest/run-summary disclosure exactly.

## 4. Per-surface results (directional; n = one estate, one engine generation)

| Surface | Items | Arm A pass | Arm B pass | Band (>= A-2) | Result |
|---|---|---|---|---|---|
| agent-core | 11 | 28 | 21 | 26 | MISS (-5) |
| channels | 11 | 27 | 27 | 25 | ok |
| cli-api | 10 | 23 | 21 | 21 | ok (at band) |
| cron | 13 | 34 | 33 | 32 | ok |
| gateway | 10 | 22 | 20 | 20 | ok (at band) |
| kanban | 10 | 19 | 18 | 17 | ok |
| persistence-state | 10 | 19 | 17 | 17 | ok (at band) |
| skills-runtime | 10 | 15 | 17 | 13 | ok (B above A) |
| tools | 15 | 38 | 33 | 36 | MISS (-3) |
| **total** | 100 | **225** | **207** | — | — |

All surfaces carry n >= 10 items (30 rows/arm); no resolution caveat required. Partial results
are kept in the record and never counted as pass (per-surface partial counts in the attached
results.json).

Other thresholds (computed here, never accepted):

- Tokens (median per-row prompt_tokens_raw + completion_tokens): A 63575.0, B 63014.0,
  B/A = 0.9912 <= 1.10 PASS (item-level secondary ratio 0.9909). Falsifier note: the delta sits
  inside the measured cache-reuse noise band (reuse rate A 1.9% / B 3.5%) -> directional-only.
- Wall (median wall_s, interleaved load): A 10.5375 s, B 9.5165 s, B/A = 0.9031 <= 1.25 PASS.
  Queue-depth falsifier: max ratio 1.0 (median 0/0) -> wall delta NOT load-attributable.
- TTFT (p95 ttft_s, nearest-rank): A 21.413 s, B 15.809 s, B/A = 0.7383 <= 1.50 PASS; every row
  carries queue_depth (falsifiable claim).
- Energy: report-only, no gate at v1 — whole_lab series, delta 0.080 kWh (6187.510 -> 6187.590),
  counter-resolution caveat documented; engine-host upper-bound caveat applies; averaged watts
  not used.

Act-shape secondary read: narrow-repeated A 221 / B 203 (of 246 rows each; delta -18);
novel-contested A 4 / B 4 (of 54 each). The accuracy regression is concentrated in the
narrow-repeated act shape; novel-contested is at parity.

Disclosures verified against bytes: max_tokens asymmetry real (Arm A 44/300 completions > 1024,
max 8191; Arm B capped 1024 — completion-length/ttft comparability caveat stands); engine served
model stable start/stop (Qwen4-35B-A3B-GSQ-RCO-Swift-Q3_K_XL.basalt, generation guard every 20
pairs); nulls kept (492 audit_label nulls = non-semantic rows; 0 nulls in any metric field).

## 5. Findings for the receiving cell (not verdict-changing; reported, never waived)

1. Campaign MANIFEST.json lacks the section-5-required suite sha256 field. Suite pin verified
   independently at certify time (pins.txt 90955e6f == cite; suite bytes 16/16 OK), so the
   section-9.6 digest pair holds; the manifest schema gap is recorded for the campaign lane.
2. Section-9 gate 7 (no-Python gate + fail-closed exercised in the run, not claimed): the
   campaign prechecks.txt (12 checks) does not exercise them; they were exercised live on the
   acceptance-suite leg (ACC-EHERMES-001 r3, t_c6f03a76, against repo bytes at 29903fa). The
   repo has since moved to arm-b pin 4815c7d (exec path + 2 fixes). The cell should note the
   gap or re-exercise at the arm-b pin.
3. The campaign card handoff metadata transcribed the seed as 1028308765543232 (truncated);
   the manifest record 10283087655432328115 is authoritative and was reproduced exactly.

## 6. Handover (D-148 two-signature)

This quality-acceptance signature is ADDITIVE to the cell's operational-acceptance signature —
the second distinct signature, never substituted by either. Root cell t_462f8784 closes the
handover; this seat never closes its own verification work (D-058). The verdict above is issued
by the certifying seat against the pre-registered thresholds and is not waivable here.

*End of r1. Attached evidence: certification results.json (58 checks), certify.py (independent
reproduction script), this doc.*
