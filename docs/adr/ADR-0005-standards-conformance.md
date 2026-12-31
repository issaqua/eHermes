# ADR-0005: Standards conformance — SCS-0 r11 (ratified) binds now; DCS r1 (proposal) binds forward with per-module re-check markers; family clauses encoded

- **Status:** Accepted (2026-12-31)
- **Deciders:** solution-architect@cell/foundation-services (Keystone), kanban t_17358e25

## Context

Two standards bind eHermes deterministic code, in different states:

- **SCS-0 Semantic Coding Standard, r11 — RATIFIED** (CHG-2026-1219-01, ratified 2026-12-29, CAB-2026-1224-02; routing row `estate/standards` in business-process/org-routing/persona-scope-routing.yaml shows status `wired`, validator `scripts/scs0_intake_lint.py`, confidence `measured`, last_revalidated 2026-12-31). SCS-0 governs semantic/delegation artefacts: semantic code IS documentation — the eleven-field schema (BLUF, intent, SIPOC, constraints, measures, provenance, disposition, verification seam, information requirements, dependencies).
- **DCS proposal r1 — NOT RATIFIED** (estate repo hermes_agent path `estate/home/research/papers/deterministic-coding-standard-proposal-2026-12-30-r1.md`; council review org:A-2130 due 2027-01-02; principal proceed-ruling 2026-12-31, next rung CAB; ratification CHG-2026-1231-01 in flight). DCS rules: R1 comment-surface separation (no documentation comments in deterministic code files; why lives in design/ops docs), R2 quality/security separation BOTH families (acceptance external to maker, D-058), R3 coder-local tests are dev loop not acceptance, R4 least context (code/ docs/ qa/ surface separation), R5 language whitelist Erlang+Rust.

Settled family clauses (org decisions, not proposals): **D-2128** — code/comment separation and QA separation for DETERMINISTIC code only; **chaos/malice tests external and separate for BOTH families**; **D-058** — maker ≠ verifier: the build leg (t_c9fe8ef1) may not author the suite that accepts it (t_fdf417fb, quality-engineer).

## Decision

1. **SCS-0 conformance (binding now):** every design artefact in this repo — the design doc, these ADRs, child-card specs — follows the SCS-0 field discipline (BLUF first, provenance, verification seam). eHermes *code* is deterministic family, so SCS-0's code-level rules do not reach it; SCS-0 governs the artefacts that describe and delegate the work.
2. **DCS r1 conformance (binding forward, marked unratified):** eHermes is written to DCS r1 *as proposed* — R1: no documentation comments in `.erl` files (the why lives in this `docs/` tree); R4: `src/` (code), `docs/` (design), `test/` (coder-local), `qa/` or external suite repo (acceptance) surface separation; R5: Erlang only, consistent with ADR-0004. **Every module in the build leg carries a `DCS-R1-UNRATIFIED` note in its parity-map row** so the leg can be re-checked when the standard amends (council due 2027-01-02). If the ratified DCS differs from r1 bytes, affected modules are re-verified against the ratified text — the design does not assume r1 survives amendment.
3. **Family clauses encoded as build constraints:** D-2128 separation applies to the deterministic family only (eHermes code); semantic artefacts (card bodies, this ADR set) are exempt from R1/R4 per DCS r1 §2a and governed by SCS-0 + D-058 sampling. Chaos/malice tests live in a separate external surface for both families — never inside `src/` or the deterministic suite. D-058: acceptance suite authored by quality-engineer from these ADRs before the build ships (red-from-birth), builder may not modify it.
4. **One standard = one enforcing test:** SCS-0 → `scripts/scs0_intake_lint.py` (estate, wired); DCS r1 → no validator ships yet (proposal §2 anti-slide-ware: binds nothing until routing row + validator ship in the same record) — therefore eHermes' DCS conformance is *design-stage discipline with a re-check marker*, not a claimed enforced gate. The no-Python pipeline check (ADR-0004) is the one hard executable standard-gate in-tree.

## Options considered

1. **Wait for DCS ratification before building.** Rejected: principal proceed-ruling 2026-12-31 authorises work along the D-694 ladder; building to r1-as-proposed with re-check markers loses nothing if r1 amends (markers force re-verification) and unblocks the build leg now.
2. **Treat SCS-0 as governing eHermes code.** Rejected: DCS r1 §2a (principal-tested boundary) — SCS-0's eleven fields are descriptive declarations for semantic artefacts; executable Erlang is deterministic family. Mixing them would mis-apply both.
3. **Claim DCS-enforced gates in CI.** Rejected: anti-slide-ware convention — no validator exists; a claimed gate with no wired runner is shadow architecture.

## Consequences

- Build leg re-reads DCS r1 before shipping and notes any amendment (its card body already requires this); parity-map rows carry the unratified marker per module.
- Acceptance leg's suite traces each check to an ADR id and to the family clause that requires it; chaos/malice checks are filed in the external surface, cited not embedded.
- When DCS ratifies (CHG-2026-1231-01 → CAB), a re-check pass runs over marked modules; if r1 bytes changed, affected rows are re-verified and this ADR is annotated by supersession if the ruling moves.