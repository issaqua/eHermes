# eHermes A|B frozen task corpus — EHCB-2026-12-31-r1

Governing spec: `docs/AB-PROTOCOL-2026-12-31-r1.md` (sha256
`c982da6c17a265a0ecc7019fa3293aa75c1b4a2a529ff4c28a045dc951524323`), section 6.
Authorship: quality-engineer (acceptance side; the builder may NOT author the
corpus, D-058/D-074). Frozen 2026-12-31 (AEDT).

## Layout

- `items/<surface-id>.json` — one file per parity surface; each file carries
  `surface` + `items[]`.
- `MANIFEST.json` — per-item sha256 (canonical-JSON scheme, see below),
  surface counts, usage weights + attribution table, quarantine list, oracle
  pins, act-shape counts.

## Item schema

Each item: `item_id`, `task_class` (= parity surface id), `act_id`,
`act_shape` (`narrow-repeated` | `novel-contested`), `prompt`,
`oracle` (`source` = pinned path + sha256 + locator, `value`),
`grader` (spec object).

Deterministic grader types: `exact_match` (trim + equal), `contains`
(substring), `int_eq`, `set_eq` (sorted, parse JSON array or comma list),
`regex`. Semantic items (`novel-contested`) carry grader type `semantic` with
a rubric and audit label `sampled-deliberation-tier` (sampled at campaign
time, protocol section 4 `audit_label`).

Per-item sha256 scheme: sha256 of the item object serialized as canonical
JSON (sorted keys, separators `(",",":")`, UTF-8). Verify with:
`python3 -c`-free one-liner equivalents in any language that emits sorted-key
compact JSON.

## Running the corpus

The campaign harness (protocol section 5 manifest) feeds each item's `prompt`
through each arm's admission path, captures the response, and grades it
against the item's `grader` spec. R = 3 repeats per (item, arm) and the repeat
/ interleave seeds are recorded in the CAMPAIGN manifest, NOT in this freeze
(protocol section 6 sampling clause). The frozen corpus is admitted in full:
no cherry-picking, no dropping nulls (section 8).

## Replay (protocol section 10)

1. Verify `MANIFEST.json` per-item sha256 against committed bytes.
2. Verify `oracle_pins` (protocol doc, map.yaml, parity report, eHermes
   bytes commit).
3. Re-enumerate parity surfaces from the live service map
   (`business-process/ops/service-map/map.yaml`, hermes_agent repo) and
   confirm coverage >= 10 items per surface — the map governs, not memory.

## Surface counts and weights

100 items, minimum 10 per surface; remainder (10) allocated by largest
remainder on measured usage weight = consumer + job register rows attributable
per surface (attribution table in MANIFEST.json; weights: tools 6, cron 4,
agent-core 1, channels 1). Counts: agent-core 11, gateway 10, channels 11,
tools 15, cron 13, kanban 10, persistence-state 10, skills-runtime 10,
cli-api 10. Act shapes: 82 narrow-repeated, 18 novel-contested (2 per
surface).

## Quarantine

Applied at freeze: the quarantine list is EMPTY. Rationale and the two
checked model-facing task sets (3sx A-001 task set; std-quality-* seeds) are
in MANIFEST.json. Forward rule: any item later used to tune a later model
moves to the list via a quality-lane edit row with cause and is excluded from
subsequent campaigns.

*End of r1. Amendments ride the quality lane: edit row with cause, fresh
digest pin, re-verify protocol section 9 gate.*