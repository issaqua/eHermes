# eHermes A|B Measurement Protocol and Admission Ledger — r1

**Doc id:** `AB-PROTOCOL-2026-12-31-r1`
**Status:** REGISTERED — committed to `issaqua/eHermes` before any build leg fires and before any eHermes function goes live.
**Authored by:** quality-engineer@task/t_15438f4c (acceptance side; D-058 independent of builders)
**Date:** 2026-12-31 (AEDT)
**Digest pin:** the sha256 of this file at authoring is recorded on kanban card t_15438f4c (cite comment + completion metadata) — NOT inside this file (a document cannot carry its own digest). Any edit to these bytes requires a quality-lane edit row with cause and a re-issue at r2 with a fresh pin; silent re-pin is forbidden.
**Supersedes:** nothing (first revision).

---

## 1. Purpose and scope

This protocol governs every A|B measurement between **eHermes** (the Erlang/OTP rewrite) and the **upstream hermes-agent v1.1 baseline**, and every admission-ledger row captured once eHermes functions go live. It is a **precondition of any build leg**: no eHermes function ships, and no arm run starts, before this document is committed and the frozen corpus exists (§6). Estate practice, principal direction 2026-11-28, verbatim from the register row: data not captured at first contact is unrecoverable — the protocol must exist before the first live call, not after.

Principal direction 2026-12-31 (parent card t_462f8784, verbatim): the conversion "must pass A|B testing"; "The specifier writes protocol + corpus FIRST; it is a precondition of any build leg, not a late gate."

Scope of measurement: the same frozen task corpus run through both implementations, scored on tokens, execution time, and accuracy, **per parity surface** — never as one blended number.

**Parity scope — RULED by principal (Marcus, 2026-12-31, verbatim):** *"We want gateway, channels tools cron and kanban"* + *"Everything we are using today, we want to be able to use in the eHermes."* Parity scope is therefore the **FULL estate surface**, enumerated from the estate service map (`business-process/ops/service-map/map.yaml`, hermes_agent repo) — "today" is measured from the map, not remembered (§6). This ruling landed after decomposition; this protocol is scoped to it.

## 2. Normative precedents (cited, not paraphrased loosely)

| Precedent | What binds here |
|---|---|
| org:A-559 (principal direction 2026-11-28, verbatim in row) | ONE ledger row per prompt at admission, joinable; fields incl. consumer label, task_class, act_id, admit/defer/skip + reason, engine/slot, queue_depth at admission, prompt tokens raw vs prefill vs cache-reused, completion tokens, ttft_s, wall_s, outcome, sampled audit label; contemporaneous control; cache-order control; load as covariate (arms interleave, not block); deferred work replayed on a sample and priced; pre-registered falsifier per metric; nulls kept; directional-not-rates labelling (n = one estate, one engine generation); hardware + energy columns joinable from day one. |
| org:A-962 ruling (principal, 2026-12-06) | A|B testing with different models/engines is a named control requirement; the Act half waits for sandboxing because rollback + A|B are the guards. Binding here: **model and engine pins are per-row facts; a model/engine change mid-campaign voids the campaign** (contemporaneity), because drift otherwise reads as improvement. |
| bSculta A|B (DCS efficacy: run 1 = baseline/comments-in-code, run 2 = DCS; council org:A-2130, CAB-2026-1231-01) | run 1 is the **baseline arm**, run 2 the treatment arm. Auditor-seat lesson (CAB RF-3): a baseline arm that is unpinned or narrated proves nothing — **Arm A's baseline run must produce committed ledger rows and raw artefacts on disk**, digested, before any treatment claim. |
| org:D-058 / D-074 | maker != verifier; the builder may not author the corpus, the suite, or the acceptance of its own work. Corpus authorship (§6) sits with the acceptance side. Certification is by parent-run reproduction, never builder-reported numbers. |
| Principal, 2026-11-28 (fourth sitting, verbatim) | "Wait for both of these please #Rex - we want measurements against a common start point" — no arm runs until protocol **and** frozen corpus are both committed. |
| Principal direction 2026-11-28 (batch 2) | Publication scope: tokens/time/accuracy **plus** hardware, energy and per-seat figures, with full methodology so others can repeat — hence §4 energy/hardware columns are mandatory, not optional. |
| Principal ruling 2026-12-31 (parity scope, verbatim via root card) | "We want gateway, channels tools cron and kanban" + "Everything we are using today, we want to be able to use in the eHermes." — parity scope is the FULL estate surface, enumerated from the service map (§6); a corpus scoped narrower than the ruling is out of protocol. |

## 3. Arm definitions and pinning rule

### 3.1 Arm A — upstream baseline (the control)

- **Repository:** `https://github.com/NousResearch/hermes-agent` (upstream; estate credential is read-only on upstream).
- **Pin (measured 2026-12-31 via `git ls-remote --tags`):** tag **`v1.1.2`** → commit **`d8778557d325ba4ad5c7da02ec9717c7e7b72e66`**. Corroboration: the architecture leg (t_17358e25) workspace checkout sits at the same commit with `v1.1.2` among its points-at tags.
- **Ratification gate:** the architecture ADR (t_17358e25) ratifies the exact tag/commit for "v1.1". The ADR's ratified pin governs. If it differs from the pin above, this protocol is **re-issued with cause** (quality-lane edit row, r2, fresh digest pin) **before the first arm run**. Never `latest`; never a floating branch.
- **Reproducibility commands:**
  ```
  git clone https://github.com/NousResearch/hermes-agent
  git -C hermes-agent checkout d8778557d325ba4ad5c7da02ec9717c7e7b72e66   # or the ADR-ratified v1.1 pin
  git -C hermes-agent rev-parse HEAD   # must equal the pin recorded in the run manifest
  ```
  Arm A runs the upstream's own build and runtime (upstream is Python; the no-Python constraint binds **eHermes only**, not the baseline arm).

### 3.2 Arm B — eHermes under test

- **Repository:** `https://github.com/issaqua/eHermes`.
- **Pin rule:** the eHermes commit digest actually executed, recorded in the run manifest AND on every ledger row (`arm_b_commit`). The pin is the tested bytes, never "current main".
- **Boundary gates exercised in every run (not claimed):** zero-Python pipeline check passes on the Arm B tree; fail-closed write refusal (writes rejected when replica count < N) demonstrated live; epoch fence exercised.

### 3.3 Shared pins (both arms, per row)

- **Model pin:** model name + config digest, identical across arms within a campaign. Recorded per row. A model or engine-build change between arms or mid-campaign **voids the campaign** (A-962 contemporaneity; A-559 drift hazard: the estate swaps models and engine builds often).
- **Engine/slot:** the same serving engine and slot class for both arms; slot id and queue_depth captured at admission per row.
- **Campaign window:** both arms run inside one campaign window on one engine generation. Arm A is the contemporaneous control lane — it is never "last month's numbers".

## 4. Admission ledger schema

One row per prompt **at admission**, append-only, hash-chained. Required fields (A-559 clause 1 extended for eHermes A|B):

| Field | Type | Notes |
|---|---|---|
| `schema_version` | int | `1` for this revision |
| `prompt_id` | string (uuidv7) | partition-safe global id; hand-rolled hex forbidden (Mnesia measured fact) |
| `campaign_id` | string | one campaign window; one engine generation |
| `run_id` | string | one admission pass within the campaign |
| `arm` | enum `A`\|`B` | |
| `corpus_item_id` | string | join key component (§7) |
| `repeat_index` | int | join key component; R per §6 |
| `consumer_label` | string | A-555 clause: without it no arm is attributable |
| `task_class` | string | parity surface id from the §6 enumeration (map-governed) |
| `act_id` | string | act resolved at routing |
| `admission_decision` | enum `admit`\|`defer`\|`skip` | + `admission_reason` string |
| `engine_slot` | string | serving slot id |
| `queue_depth_at_admission` | int | load covariate; every row carries it (A-559 clause 4) |
| `model_pin` | string | model name + config digest (§3.3) |
| `prompt_tokens_raw` | int | |
| `prompt_tokens_prefill` | int | cache-order control: raw / prefill / reused reported **separately**, never blended (A-559 clause 3; measured reuse on basalt was 88.6% of prompt tokens) |
| `prompt_tokens_cache_reused` | int | |
| `completion_tokens` | int | |
| `ttft_s` | float | seconds |
| `wall_s` | float | seconds; monotonicity checked at analysis (negative wall = INVALIDATED row) |
| `outcome` | enum `success`\|`deferral`\|`skip`\|`error` | |
| `accuracy_result` | enum `pass`\|`fail`\|`partial` | graded against the item's golden/oracle (§6) |
| `grader_id` / `grader_digest` | string | deterministic grader preferred; id + sha256 of grader bytes |
| `audit_label` | string\|null | sampled deliberation-tier audit label (A-559 clause 1); null when not sampled |
| `energy_kwh_delta` | float | joined by **counter delta** (total_increasing kWh at arm start/stop), never averaged watts |
| `energy_series` | enum `engine_host`\|`whole_lab` | two series reported; plug map caveat: right plug carries cn5+sn0 (firecrawl/comfyui) so engine-host energy is an **upper bound** until a per-pod split exists |
| `hardware_id` | string | host/slot hardware identity (publication scope ruling) |
| `arm_a_commit` / `arm_b_commit` | string | the arm pin actually executed (§3) |
| `protocol_doc_sha256` | string | cite-time digest of THIS document as admitted under |
| `admitted_at` | string (UTC ISO-8601) | |
| `prev_row_sha256` | string | hash chain: digest of the previous row in the campaign file |
| `row_sha256` | string | sha256 of the canonical-JSON row content |

**Row rules:** canonical JSON (sorted keys, no insignificant whitespace) → `row_sha256`; chain `prev_row_sha256` to the previous row; append-only, no deletion path; a row whose digest chain breaks is INVALIDATED, and the campaign re-runs from the break.

## 5. Run manifest (per campaign)

Committed beside the ledger rows: `campaign_id`, interleave rule + **seed**, repeat count R, arm pins (both commits + model pin + engine/slot), corpus manifest sha256 (§6), protocol doc sha256, suite sha256 (acceptance suite, t_fdf417fb), energy counter readings at start/stop, ledger file counts + digests, and the falsifier table version (§8).

## 6. Corpus specification and workload mix

- **Size:** 100 items (A-560 precedent: a 100-task frozen holdout), with a **minimum of 10 items per enumerated parity surface** and the remainder allocated proportional to measured usage weight (consumer/job rows on the map).
- **Parity surfaces — enumerated from the estate service map** (`business-process/ops/service-map/map.yaml`, refreshed 2026-12-30; re-enumerated at freeze time, the map governs): the principal's named surfaces (gateway, channels, tools, cron, kanban) plus everything the estate uses today:
  1. `agent-core` — agent loop / session state (`wl/int/hermes` hermes-deployment; the conversion's core surface)
  2. `gateway` — ingress + routing (`ep/hermes.int:8642`, `ep/router.inpod:18434`, `wl/int/traefik-int`)
  3. `channels` — message surfaces (`con/telegram-notify`, `con/hermes-*` Home Assistant tool integrations, `ep/hermes-hdash.int:9119`)
  4. `tools` — tool execution (`con/hermes-web-research` → firecrawl/searxng, `con/hermes-image-gen` → comfyui, `con/hermes-arr-skills` → arr stack, `con/hermes-decision-model`, `con/hermes-main-path`, `con/hermes-aux-routing`)
  5. `cron` — scheduled work (`job/job-learning-loop-carrier`, `job/job-engine-health-existing` registered-live; the basalt cron-pin mass, A-541 denominators)
  6. `kanban` — the estate board system (the system this decomposition itself runs on)
  7. `persistence-state` — storage/state surface (storage register; Mnesia backend is a principal requirement, t_5983e246)
  8. `skills-runtime` — the estate skills surface
  9. `cli-api` — CLI/API surface (`hermes` CLI, `ep/hermes.int` API, dashboard)
  The architecture ADR (t_17358e25) may amend the surface list **with cause before freeze** (re-issue note in the manifest); the map, not memory, is the enumeration source at freeze time.
- **Act shape within surface:** each item also carries an act shape (`narrow-repeated` vs `novel-contested`, A-559's Cloudflare-analogue reading) — arms are measured **by act shape, not by model size**; a single blended accuracy across surfaces or act shapes hides the finding and is inadmissible. Deltas are reported per surface, with the act-shape split as the secondary read.
- **Per-item content:** prompt text, expected golden/oracle, grader spec (deterministic grader preferred; semantic items carry a sampled deliberation-tier audit label), `task_class` (= parity surface id above), `act_id`, act shape.
- **Authorship:** acceptance side (quality-engineer / quality-architect). **The builder may not author the corpus** (D-058/D-074; poisoned-benchmark evidence shows contamination survives re-training). Tasks used to tune any later model go on the **quarantine list** and are excluded from the corpus.
- **Freeze:** corpus bytes committed to `corpus/` in this repo with a `corpus/MANIFEST.json` (per-item sha256, surface counts, quarantine list). **No arm runs before the corpus is committed** (principal: common start point). A third party replays the corpus from the committed bytes + manifest, or — before freeze — reconstructs it from this section alone.
- **Sampling:** the frozen corpus is admitted in full; no cherry-picking, no dropping nulls (§8). **Repeats: R = 3 per (item, arm)** (A-559 cost model: five-functions × two-arms × three-repeats budgeting); the repeat seed and interleave seed are recorded in the manifest.

## 7. Join key and storage

- **Join key:** `(campaign_id, corpus_item_id, repeat_index)` joins Arm A rows to Arm B rows. Every metric delta is computed on joined pairs; an unjoined row is a completeness failure, not a missing data point.
- **Storage of record:** `ledger/<campaign_id>/rows-NNN.jsonl` committed to this repo, plus the §5 manifest. **Durability belongs to the Git mirror, not the Mnesia commit** (measured 2026-11-12: a surviving minority accepts writes silently; a crashed disc-copy rejoin can discard acked writes). Runtime Mnesia is eHermes's store; the committed, hash-chained jsonl is the ledger of record and **survives any rebuild** — rows are bytes in the repo, re-verifiable by digest chain.
- **Raw artefacts:** per-run engine logs and grader outputs committed under `ledger/<campaign_id>/artefacts/` (bSculta lesson: baseline arm pinned on disk with measure records, not narrated).

## 8. Analysis: parity, regression, falsifiers

Computed **per parity surface** (§6 enumeration) on joined pairs; nulls kept in the record; labelling is **directional** (n = one estate, one engine generation — every figure is directional, never a rate claim). Surfaces with n < 10 items carry an explicit resolution caveat in the verdict.

Pre-registered thresholds (r1; amendment = quality-lane edit row with cause + re-issue):

| Metric | Parity band | Regression flag | Falsifier (what would prove the claim wrong) |
|---|---|---|---|
| Accuracy (`accuracy_result` pass count, per surface) | Arm B ≥ Arm A − 2 items per surface | worse than the band | Arm B pass count below band on any surface → the parity claim is falsified for that surface; report, never waive |
| Tokens (median per-item `prompt_tokens_raw` + `completion_tokens`) | Arm B ≤ 1.10 × Arm A | above band | token delta inside the measured cache-reuse noise band is reported directional-only; raw/prefill/reused stay separate |
| Wall (`wall_s`, median, interleaved load) | Arm B ≤ 1.25 × Arm A | above band | queue_depth covariate diverges >2× between arms → wall delta attributed to load, campaign re-interleaved |
| TTFT (`ttft_s`, p95) | Arm B ≤ 1.50 × Arm A | above band | TTFT measured 21 s→894 s on this engine purely with load (A-559): a TTFT claim without queue_depth per row is unfalsifiable |
| Energy | report-only (no gate at v1) | — | engine-host series is an upper bound (plug-map caveat §4); averaged-watts energy is inadmissible |
| Completeness | 100% of (item, arm, repeat) rows present, all §4 required fields populated, digest chain intact | any gap | any missing/unjoinable row → campaign is INCONCLUSIVE, not parity |

**Verdict vocabulary:** `PARITY` / `REGRESSION` / `INCONCLUSIVE` (with cause). A threshold miss is reported as a fail by the certifying seat and is **not waived** (battery card t_c6f03a76). Certification is by parent-run reproduction against the pinned suite; builder-reported numbers are never accepted (D-058).

**Budget:** idle windows only, ~4 engine-hours/week (principal ruling 12-28). At the A-559 measured rates (50–80 engine-min per 100-task arm at 50k context), the priority queue is: **baseline campaign (Arm A rows) first**, then Arm B campaign, then any function-level deltas. Arms run only inside D-161 idle windows (catnap gate) so measurement never competes with principal-facing traffic.

## 9. Handover gate (all must hold)

1. This protocol committed and dated **before** the first eHermes function goes live (this file; digest pinned on card t_15438f4c).
2. Frozen corpus committed + manifest sha recorded; quarantine list applied.
3. Arm A baseline rows committed on disk (bSculta lesson) before any Arm B treatment claim.
4. Ledger completeness + digest chain intact (§8 completeness row).
5. Every pre-registered threshold met per parity surface, or the miss reported as REGRESSION/INCONCLUSIVE — never waived.
6. Digest pair check at certify time: cite-time sha256 (protocol, corpus, suite) == run-time sha256; mismatch without a quality-lane edit row = FAIL ("bytes moved mid-build").
7. No-Python gate and fail-closed write behaviour **exercised in the run**, not claimed.
8. Independent reproduction by the certifying seat (parent-run); quality-acceptance signature additive to the cell's operational-acceptance signature (D-148 two-signature handover).

## 10. Replay procedure (from this document alone)

1. Verify pins: `git ls-remote --tags https://github.com/NousResearch/hermes-agent` → v1.1.2 = `d8778557…`; check the architecture ADR's ratified pin matches or a re-issue exists.
2. Check out Arm A at the pinned commit; build per upstream's own instructions; record `rev-parse HEAD` == pin.
3. Check out Arm B at the manifest's `arm_b_commit`; verify zero-Python pipeline check passes.
4. Verify corpus: `corpus/MANIFEST.json` per-item sha256 vs committed bytes; re-enumerate parity surfaces from the live service map and confirm corpus coverage ≥ 10 items per surface (§6 — the map governs, not memory).
5. Run the frozen corpus through each arm's admission path, interleaved per the manifest seed, R repeats, one campaign window, one model pin; capture every §4 field per row (queue_depth at admission; energy counter deltas at arm start/stop).
6. Append rows to `ledger/<campaign_id>/rows-NNN.jsonl` with the hash chain; commit rows + manifest + artefacts.
7. Join on `(campaign_id, corpus_item_id, repeat_index)`; compute per-surface deltas; apply §8 thresholds; emit verdict with falsifier readings; nulls kept.
8. Certify by reproduction: re-run independently, compare digest pairs (§9.6), sign additively (D-148).

## 11. Provenance

- Register rows: org:A-559 (protocol schema), org:A-560 (frozen holdout), org:A-962 (A|B ruling), org:D-553 (admission process ruling), org:D-058 (maker != verifier), org:D-146/D-148 (seat + two-signature handover).
- Principal rulings: 2026-11-28 direction + batch-2 rulings (via org:A-559 row and `memory/research/prompt-admission-precursor/2026-11-28-ruling-and-benchmark.md`); 2026-12-31 parity-scope ruling (root card t_462f8784, verbatim: "We want gateway, channels tools cron and kanban" / "Everything we are using today, we want to be able to use in the eHermes").
- Surface enumeration source: `business-process/ops/service-map/map.yaml` (hermes_agent repo, refreshed 2026-12-30) — workloads, endpoints, consumers, jobs registers; the map governs at freeze time.
- Precedent docs: `memory/research/prompt-admission-precursor/2026-11-28-ruling-and-benchmark.md` (estate repo hermes_agent); bSculta A|B council packets `business-process/change-management/inputs/persona-council-2026-12-30-dcs-proposal/` + CAB-2026-1231-01 votes.
- Measured facts cited: upstream tag digests via `git ls-remote` 2026-12-31; cache reuse 629,155,932/709,788,133 = 88.6%; TTFT 21 s→894 s with load; Mnesia durability facts 2026-11-12; plug map (right plug = cn5+sn0 = engine circuit, upper bound).
- Kanban: parent t_462f8784; legs t_17358e25 (architecture, pin ratification), t_5983e246 (Mnesia), t_c9fe8ef1 (build), t_fdf417fb (acceptance suite), t_c6f03a76 (battery + certification — consumes this protocol).

*End of r1. Amendments ride the quality lane: edit row with cause, re-issue at r2, fresh digest pin, re-verify §9 gate.*
