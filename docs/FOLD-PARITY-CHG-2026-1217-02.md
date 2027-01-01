# FOLD-PARITY evidence — CHG-2026-1217-02 dispatch-side infra-failure exemption

Fold spec: `docs/adr/ADR-0007-dispatch-infra-exemption-fold-spec.md` (c83ded4).
Per AB-PROTOCOL-2026-12-31-r1 §3 pin rule: the digest below is the TESTED
BYTES, never "current main".

## Tested commit

- Fold commit: `00a9571d57c5a9e14c5be4bb81b07dccedb220520e22090344b904c420feb799`
  (issaqua/eHermes main; parent 551cc13 — concurrent exec-path lane,
  byte-identical working copies excluded from the fold commit).
- Tree state tested: fold commit bytes; build 42 beams; no local edits after
  test runs.

## §2 sha256 verification reference (ADR-0007 §2, re-verified at fold time)

| Artefact | Pinned sha256 | Result at fold time |
|---|---|---|
| `infra-exemption.patch` | `19a76d2d343588bd5a9d2c087e0901c0995679b84943fcfeed0548d94f499b0b` | MATCH |
| Proposed variant `kanban_db_dispatch.py` | `5fb35a856238ee79fa8fe70c084da9717b71164b04ddb41f9b679784ca8b6719` | MATCH |
| Base bytes `patch/base/kanban_db_dispatch.py` + live install | `a6a29f18e22626f21af1cc7bffd5c7a7b386af135e7a4a24e2b49b5617765b0b` | MATCH |
| Install-stamp commit | `caafe5389ae585ef77387a962aee05b1bcf17029` | MATCH |
| Certified branch head (`fix/chg-2026-1217-02-pr-base-caafe538`, origin ls-remote) | `1be3d2a34bbdf02d8c0403ccab8c458c301a616e` | MATCH |
| Reference guard test `test_infra_exempt_guard.py` (not CHG-pinned) | `0844613fb7d4eb7cdd2c0766bec1ddd7f18889b4f0197b9cc54c1d8b85054677` | recorded |

Zero abort triggers fired (ADR-0007 §5).

## Guard battery V1–V5 (ADR-0007 §3 M12; adapted to eHermes Erlang layout)

Runner: `test/infra_exempt_guard.escript` via `scripts/run_tests.sh`.
Fixtures byte-identical to the certified Python guard (marker text,
signature `infra:Kanban owner refused: Kanban execution unknown; retained
by owner`, lock `guardhost:424242`). Run 2027-01-01 on the tested commit:

| Case | Certified expectation (proposed variant) | Fold result |
|---|---|---|
| V1 exempt requeue | S1–S4 all hold → infrastructure requeue; failure counter untouched; circuit breaker never trips | PASS |
| V2 cap-2 sticky + escalation | 3rd same-signature death → sticky block, exactly one counted hit, `infra_cap_escalation` event, incidents-board ticket; 4th death dedupes on the claims key (`already_escalated`) | PASS |
| V3a protocol-violation guard | unchanged counting path | PASS |
| V3b generic crash counting | unchanged counting path | PASS |
| V3c owner-restart not exempt | S3 pid mismatch → counted (I-1591 class) | PASS |
| V3d terminal-provider sticky | unchanged sticky-at-first path | PASS |
| V3e quota-wall never counted | unchanged uncounted path | PASS |
| V4 kill-switch | `HERMES_KANBAN_INFRA_EXEMPT=0` → pre-change accounting, no redeploy; re-enable restores exemption | PASS |
| V5 cooldown spacing | `infrastructure_cooldown` defers requeue within window (crashed + spawn_failed observable) | PASS |

Battery total: 9/9, 0 failures. Certified reference counts: base 14/14 exit 0,
proposed 19/19 exit 0 (CHG §8) — the Erlang adaptation covers the dispatch
path clauses (a)–(e) of card t_53816fb8 one-for-one.

## Other gates on the tested commit

- `scripts/build.sh`: build ok, 42 beams.
- `scripts/run_tests.sh`: contract test 0 failures; guard battery 9/9.
- Dialyzer source-mode (`otp-extra` 6.0.2 + PLT erts/kernel/stdlib/mnesia/crypto):
  passed successfully, zero warnings (typespec-gated).
- `qa/ACC-EHERMES-001/run_suite.sh` (r3, pinned bytes untouched): deterministic
  rows all pass incl. DCS-1 (parity-map kanban row extended with the three
  fold modules) and PM-3. The 7 dynamic rows fail on `EHERMES_NODE_URL` unset
  (no live node this run) — environmental, not fold-attributable; they run in
  the campaign context where a node is up.

## Interpretation decisions recorded (spec-shape fidelity)

1. `infra_ordinal` lives on `kanban_event` only — §3 record shape for
   `kanban_run` omits it while M6 requires the full stamp set on the event;
   shape preserved exactly as specified.
2. Claim-lock window = gen_server-lifetime `unique_integer`: stable across
   exempt requeues (S3 holds within a run), changes on restart (owner-restart
   class correctly not exempted).
3. OTP-29 host deviations measured 2027-01-01 and worked around without
   changing certified semantics: `re:run/3` options broken except `[]`/
   `[caseless]` (quota pattern verified 10/10 via `[caseless]`); `binary:find/2`
   undefined (substituted `binary:match/2`, same semantics); `string:strip/1`
   broken on binaries (used `string:trim/1`).
4. M9 idempotency key is a binary (`infra-requeue-cap-<card>-<window>`) to
   satisfy the `claim_write(binary(), ...)` contract; no DDL uniqueness
   (ADR-0006 rule 4).

## D-058 boundary

This seat never closes its own verification. The quality-engineer verification
leg follows delivery as a separate card; the certified branch diff remains the
semantic-parity review artefact (local-only per principal ruling 2027-01-01,
no upstream PR).