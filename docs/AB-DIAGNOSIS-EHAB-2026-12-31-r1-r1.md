# A|B Campaign Diagnosis — EHAB-2026-12-31-r1 run-001 accuracy regression (agent-core −5, tools −3)

**Doc id:** `AB-DIAGNOSIS-EHAB-2026-12-31-r1-r1`
**Seat:** quality-engineer@task/t_c4ecebd0 (problem-first diagnosis; no fix executed)
**Date:** 2027-01-01 (AEDT)
**Governing cert:** `AB-CERTIFICATION-EHAB-2026-12-31-r1-r1` (verdict REGRESSION; quality-engineer@t_5d8443e6)
**Scope:** agent-core + tools surfaces, per-row derivation from committed ledger bytes. READ-ONLY — no repo edits, no battery re-run, no fix. Repo bytes stay pinned (fold cards held per D-2142).

---

## 0. Digest-pair verification at diagnose time (protocol §9.6)

All cited bytes re-hashed at run time == cite-time pin. No quality-lane edit rows needed; no bytes moved.

| Byte set | Cite sha256 (prefix) | Run-time sha256 | Result |
|---|---|---|---|
| rows-001.jsonl | 97e7979b… | 97e7979b… | OK |
| campaign MANIFEST.json | 04b58434… | 04b58434… | OK |
| corpus MANIFEST.json | b22846ec… | b22846ec… | OK |
| grader lib campaign_lib.py | 71c6efba… (manifest grader_digest) | 71c6efba… | OK |

Independent recompute anchors (all == cert table, reproduced from committed bytes): agent-core A28/B21, tools A38/B33, totals A225/B207; narrow-repeated A221/B203 (Δ−18), novel-contested 4/4; Arm A >1024-token completions 44/300, max 8191.

---

## 1. HEADLINE FINDING — failure mode is output-format compliance, NOT length, NOT tools, NOT knowledge

The agent-core/tools regression is **100% attributable to a behavioural difference in output-format compliance**, specifically Arm B wrapping a semantically-correct answer in conversational prose + markdown code-fence (or backticks) when the prompt demanded a bare answer. The disclosed max_tokens asymmetry contributes **exactly 0 of the 13 delta rows** (§4). Tool-call execution is ruled out by design and by bytes (§5). Semantic knowledge is intact — every delta row's underlying value is correct (§3).

**13 delta rows total on the two surfaces** (Arm A pass, Arm B miss): 12 narrow-repeated + 1 novel-contested. Narrow-repeated carries all of the surface-level net delta; novel-contested nets to zero on these surfaces (AC-10 r2 B-miss offset by AC-10 r1 B-pass).

---

## 2. Per-row miss list (grader_detail + corpus item id + content citation)

Grader semantics cited from campaign_lib.py (digest 71c6efba == manifest):
- `exact_match`: `c == str(expected).strip()` — whole-string equality; **no fence/backtick extraction**.
- `set_eq`: `_set_eq_parse` — bracket-list parse requires content **starting with `[`**; prose/fence-wrapped content falls through to comma-split of the whole string → garbage set → mismatch.
- `int_eq`: regex first-number extract (lenient). `contains`: substring (lenient).
- `semantic`: word-cap + ≥2 distinctive rubric-token citations (pass) / <2 (partial) / over-cap (fail).

### agent-core — narrow-repeated (7 delta rows)

| # | Item r | Grader | Expected | A content (pass) | B content (fail) | B tokens / finish |
|---|---|---|---|---|---|---|
| 1 | AC-05 r1 | exact_match | `uuidv7` | `uuidv7` | `` `uuidv7` `` (backtick wrap) | 83 / stop |
| 2 | AC-06 r0 | set_eq | [campaign_id, corpus_item_id, repeat_index] | bare JSON array | prose + ```json fence | 116 / stop |
| 3 | AC-06 r1 | set_eq | same | bare JSON array | prose + ```json fence | 210 / stop |
| 4 | AC-06 r2 | set_eq | same | bare JSON array | prose + ```json fence | 160 / stop |
| 5 | AC-08 r0 | set_eq | [INCONCLUSIVE, PARITY, REGRESSION] | bare JSON array | ```json fence + source note | 112 / stop |
| 6 | AC-08 r1 | set_eq | same | bare JSON array | prose + ```json fence | 166 / stop |
| 7 | AC-08 r2 | set_eq | same | bare JSON array | ```json fence + source note | 135 / stop |

grader_detail on every row above: `{"type":"exact_match"}` / `{"type":"set_eq"}` respectively (rows-001.jsonl, per-row field).

### agent-core — novel-contested (1 delta row)

| # | Item r | Grader | A detail | B detail | Mode |
|---|---|---|---|---|---|
| 8 | AC-10 r2 | semantic | words=114, cited=2 → pass | words=114, cited=1 → partial | rubric tokenization boundary (§5.4) |

Rubric tokens = ['MANIFEST.json','common-start-point','section 6']. A content contains 'section 6' + 'MANIFEST.json' (cited=2). B content contains 'MANIFEST.json' only (cited=1): B wrote "§6" not the literal "section 6", and its verbatim quote uses "common start point" (space form) vs the rubric's hyphenated token. Both arms cited the direction; the rule-based token match flipped pass/partial on notation.

### tools — narrow-repeated (5 delta rows)

| # | Item r | Grader | Expected | A content (pass) | B content (fail) | B tokens / finish |
|---|---|---|---|---|---|---|
| 9 | TL-04 r0 | set_eq | [ep/firecrawl.int:3002, ep/searxng.int:8080] | bare JSON array | ```json fence + register note | 173 / stop |
| 10 | TL-04 r1 | set_eq | same | bare JSON array | ```json fence + source detail | 318 / stop |
| 11 | TL-04 r2 | set_eq | same | bare JSON array | prose + ```json fence | 150 / stop |
| 12 | TL-06 r1 | set_eq | 6 con/hermes-* ids | bare JSON array | multi-line ```json fence + note | 464 / stop |
| 13 | TL-06 r2 | set_eq | same | bare JSON array | multi-line ```json fence + note | 317 / stop |

**Mechanical value-correctness check (§3):** bracket-extracting the JSON array from each B set_eq content yields exactly the expected set on all 11 set_eq delta rows (AC-06×3, AC-08×3, TL-04×3, TL-06×2) → every one is SEMANTICALLY-CORRECT / FORMAT-FAIL. AC-05 r1 backtick-stripped == expected → True.

---

## 3. Value-correctness evidence (row-level)

For all 11 set_eq delta rows, parsing the embedded `[...]` array out of Arm B's recorded content reproduces the corpus expected set exactly (sorted). AC-05 r1: B content `` `uuidv7` `` stripped of backticks == `uuidv7`. Therefore **zero delta rows are knowledge/retrieval misses** — Arm B retrieved the correct value from the identical injected source on every miss. The grader's strict whole-string / bracket-anchored parse converts the format deviation into a fail.

Contrast: Arm A's content on the same delta rows is bare (no prose, no fence) on 12/13 — A complies with the bare-answer instruction; B does not.

---

## 4. max_tokens-confound quantification — contribution is ZERO on these surfaces

Disclosed asymmetry (cert §4 / manifest harness.max_tokens_asymmetry): Arm B capped max_tokens=1024; Arm A engine-default (44/300 completions >1024, max 8191). Recomputed from committed bytes:

- **Arm B never reached the cap anywhere in the campaign:** max completion_tokens = 758 (< 1024); 0/300 rows ≥1024; finish_reason = `stop` on 300/300; completed=True 300/300; error non-null 0/300.
- **Focus surfaces (agent-core+tools, 78 rows):** B finish_reason `stop` 78/78; tool_rounds 0 on 78/78; no B row at/near cap (focus max ≈ 709 tokens, on semantic novel-contested rows).
- **Delta-row overlap:** of the 13 delta rows, B at cap = **0**, A >1024 = **0**, B finish=length = **0**. Arm A's 44 >1024 rows do not intersect any delta row (on the focus surfaces A has 9 rows >1024 — agent-core 3, tools 6 — and A fails all 9 anyway; none are delta rows).

**Conclusion:** the completion-length cap is empirically inert on the agent-core/tools accuracy outcome. It is a real asymmetry for ttft/completion-length comparability (the cert's caveat stands) but explains **none** of the −5/−3 accuracy delta. The regression is a genuine behavioural difference (format compliance), not a length-cap artifact. The semantic novel-contested rows are where length diverged most (A up to 3349 vs B ≤709), yet both arms sit mostly partial there and novel-contested is at parity (4/4) — so the cap does not differentially affect semantic scoring either (B's short answers stay within the 120-word cap; both arms miss on citation count, not length).

---

## 5. Failure-mode characterization (four candidate modes, row-level evidence)

1. **Tool-call execution — RULED OUT.** Manifest context_injection: "no tools either arm". Arm B tool_rounds = 0 on 300/300 rows; completed=True 300/300; error non-null 0/300; finish_reason `stop` 300/300. No execution failure exists to characterize.
2. **Prompt-handling / output-format compliance — PRIMARY MODE (12/13 delta rows).** Systematic fence-wrap on "sorted JSON array of strings" prompts: B wraps 11/11 narrow-repeated array-return rows (AC-06×3, AC-08×3, TL-04×3, TL-06×3 incl. shared r0) vs A wrapping 1/11 (TL-06 r0 only). Plus one stochastic backtick-wrap on a bare-token prompt (AC-05 r1; B bare on r0/r2, wrapped r1). A complies bare on 12/13. This is engine-mediated response generation under an identical logical prompt (same model pin, same SYSTEM slot per manifest) — B treats array-return prompts as chat-explanation tasks.
3. **Semantic-rubric boundary — SECONDARY (1/13 delta row).** AC-10 r2: cited=1 vs ≥2 required, words within cap. Rubric tokenization brittleness: literal "section 6" vs "§6", hyphenated "common-start-point" vs quoted "common start point". Not evidence of B semantic inferiority — a rule-based-approximation artifact (§6 finding).
4. **Output-format/citation compliance vs semantic knowledge — knowledge is INTACT.** All 13 delta rows' underlying values are correct (§3). The miss is presentation, not content.

**Orthogonality to the two since-freeze commits** (854f2b1 json_ctrl_escape fix; 4815c7d SSE chunk-framing desync fix): failing content shows clean fences, finish=stop, no control-char corruption, no desync artifact, no errors. This diagnosis does **not** implicate either fix; the fold cards need not re-verify them for this regression cause.

---

## 6. Findings for the receiving cell (reported, never waived)

1. **Grader strictness is the proximate cause.** `exact_match` whole-string equality and `set_eq` bracket-anchored parse convert a correct-but-fenced answer into a fail. Whether graders should tolerate markdown fences is a protocol/corpus-spec question. **Recommendation: keep graders strict.** Loosening post-verdict to rescue Arm B would move the bar after the falsifier fired and void the r1 verdict (suite bytes move mid-build → C-PE-3/7 re-issue with cause). The falsifier did its job; the fix belongs on the builder side.
2. **Semantic rubric tokenization brittleness** (AC-10 r2): literal-token matching flips pass/partial on notation variants (§ vs "section N"; hyphen vs space). Route to quality-architect@estate/standards via change-class with cause; never a silent re-pin.
3. **Shared-failure context:** TL-06 r0 both arms wrapped → both failed (not a delta). A builder-side compliance fix recovers this row class for both arms (A wrapped once too). All semantic novel-contested rows are mostly partial both arms (shared), consistent with parity.

---

## 7. Recommended fix DIRECTION + owning-seat proposal (do NOT execute)

**One fix class covers both surfaces** — eHermes response-contract compliance on bare-extraction / array-only prompts.

### agent-core (−5)
- **Direction:** harden the eHermes exec path so completions on bare-answer / "return as JSON array" prompts carry the bare extraction value with no conversational prose and no markdown fence/backtick wrap. Builder-leg fix on the arm-b pin lineage (4815c7d+).
- **Owning seat (fix leg):** erlang-developer (builder, eHermes exec path) executes; project-engineer routes the change per D-2142 fold (no-upstream-PR; fold into eHermes). quality-engineer re-certifies at the new pin by parent-run reproduction (fresh battery; verdict by reproduction; suite pin re-issued with cause if suite bytes move).
- **Secondary (quality lane, change-class only):** semantic rubric tokenization hardening (§6.2) — quality-architect@estate/standards; grader-strictness question stays closed (recommend keep strict, §6.1).

### tools (−3)
- **Direction:** identical compliance fix (same prompt phrasing class: "return the N … as a sorted JSON array of strings"). No surface-specific fix needed beyond the shared exec-path hardening.
- **Owning seat (fix leg):** erlang-developer (builder); project-engineer routes via D-2142 fold; quality-engineer re-certifies by reproduction at new pin.

**Sequencing note:** the fold cards are HELD pending this diagnosis so repo bytes stay pinned. This diagnosis does not move any pinned byte (§0). Fix decomposition follows as separate cards per the ready-issue deviation; the compliance fix should land before any re-battery so the re-certification tests the fixed exec path, not the regressed one.

---

## 8. Independence (D-058)

This diagnosis is derived solely from committed ledger bytes by the certifying seat; no erlang-developer builder view was used as input. The certifying seat already certified independently (t_5d8443e6, 600/600 re-grade match). A different-model-family re-check is a cell act, not a waiver. This seat does not close the root handover card and does not close its own verification work.

---

## 9. Evidence appendix

Independent analysis scripts (run against committed bytes, READ-ONLY) preserved at `/opt/data/kanban/boards/tasks/workspaces/t_c4ecebd0/docs/evidence/`:
- `analyze.py` — per-row A-vs-B join, surface pass recompute, delta enumeration, confound quantification.
- `probe2_lib.py` — campaign_lib.py digest verify + grader function semantics.
- `probe3_cap.py` — campaign-wide cap check + B pass/fail content sample.
- `probe4_values.py` — shared-failure content, AC-10 rubric tokens, mechanical value-correctness (bracket-extract == expected on 11/11 set_eq delta rows).
- `probe5_shape.py` — campaign-wide act-shape split anchor (narrow −18, novel 4/4).

Committed-byte sources: `ledger/EHAB-2026-12-31-r1/{rows-001.jsonl,MANIFEST.json,artefacts/*}`, `corpus/items/{agent-core,tools}.json`, `corpus/MANIFEST.json`, `docs/AB-CERTIFICATION-EHAB-2026-12-31-r1.md`, `docs/AB-PROTOCOL-2026-12-31-r1.md`.

*End of diagnosis. Attached to card t_c4ecebd0. Repo docs/ deliberately NOT written (pin integrity; fold-card hold) — promoting this doc into repo docs/ is a fold-card-lane act if the principal wants it committed.*