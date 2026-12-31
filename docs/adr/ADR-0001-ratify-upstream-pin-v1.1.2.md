# ADR-0001: Ratify the upstream pin for "hermes-agent v1.1" — tag v1.1.2, commit d8778557d325ba4ad5c7da02ec9717c7e7b72e66

- **Status:** Accepted (2026-12-31)
- **Deciders:** solution-architect@cell/foundation-services (Keystone), kanban t_17358e25; routing row `solution-design` per persona-scope-routing.yaml (status: proposed, per-cell)
- **Consulted:** AB measurement protocol r1 (docs/AB-PROTOCOL-2026-12-31-r1.md, committed 843b6ac) — its §"arm pins" defers to this ADR as the ratifying record

## Context

eHermes converts upstream NousResearch/hermes-agent "v1.1" to pure Erlang/OTP. "v1.1" is not a single tag: the upstream repo carries 679 tags including the v1.1 series (v1.1.0, v1.1.1, v1.1.2), rc/canary/abandoned/waived variants of each, and date-versioned tags (v2026.9.x). A conversion baseline must be an exact, immutable commit — never `latest`, never a floating branch. The AB protocol r1 independently pinned v1.1.2 and states that this ADR's ratified pin governs; a differing pin would force protocol re-issue at r2 before any arm run.

## Decision

The ratified conversion baseline for eHermes is:

- **Tag:** `v1.1.2` (latest tag in the v1.1 series; GitHub releases confirm v1.1.2 as the newest 1.1.x release)
- **Commit:** `d8778557d325ba4ad5c7da02ec9717c7e7b72e66` (2026-12-27T17:27:24-08:00, "feat(plugin-catalog): update LinkBunny Exchange to 1.0.7")
- **Verification method:** `git ls-remote --tags https://github.com/NousResearch/hermes-agent` measured 2026-12-31; shallow clone at the tag checked out and HEAD confirmed equal to the digest above.

Every capability claim in this ADR set cites a repo-relative path **at this commit**. Upstream is read-only for the estate token; no upstream write is promised or made.

**Verified write scope (fact, not assumption):** GitHub API `GET /repos/issaqua/eHermes` with the estate credential (`/opt/data/bin/git-credential-env.sh`, user `issaqua`) returned `permissions: {admin: true, maintain: true, push: true, triage: true, pull: true}` on 2026-12-31. Push to eHermes main is authorized; push to upstream is not.

## Options considered

1. **Pin v1.1.0 (first tag of the series).** Rejected: the ruling says "everything we are using today" — the estate runs the newest 1.1 line; pinning the series start would convert a stale baseline and silently drop 1.1.1/1.1.2 fixes.
2. **Pin main HEAD.** Rejected: floating; the AB protocol forbids "current main" pins; HEAD (e528c598, 2026-12-31) is past v1.1.2 and unratified.
3. **Pin v1.1.2 (chosen).** Newest ratified release in the named series; matches the AB protocol's independent pin, so no protocol re-issue is triggered.

## Consequences

- The AB protocol r1 arm pin is confirmed identical — no r2 re-issue required.
- Any future re-baseline (e.g. v1.2) supersedes this ADR with a new numbered ADR; this one is never edited in place.
- Build leg (t_c9fe8ef1) and acceptance leg (t_fdf417fb) cite this digest in run manifests and ledger rows (`arm_b_commit` analogue for the architecture baseline).