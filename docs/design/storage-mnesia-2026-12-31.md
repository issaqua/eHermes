# eHermes storage design — Mnesia persistence layer (t_5983e246)

**BLUF:** eHermes persistence is a single-door Mnesia layer (`ehermes_store`, ADR-0006) whose writes are refused by the service unless N replicas are attached AND active, gated in-transaction behind an epoch fence; durability belongs to the Git mirror fed by an in-transaction write journal, not to the commit; global ids are hand-rolled uuidv7 (the `uuid` module is ABSENT on the pinned build — measured 2026-12-31); uniqueness is enforced by an id-keyed claims table written in the same transaction, never by unique secondary indexes; a read-only health endpoint exposes per-node `where_to_write`/`where_to_commit` + row digests and raises the divergence alarm; post-degradation reconciliation replays acked writes from the journal/mirror under a fresh epoch. The v1 schema covers the full estate parity surface (gateway, channels, tools, cron, kanban + the 8 service-map consumer rows) — the ADR-0006 table floor is a floor, not a ceiling.

**Stamp:** erlang-developer@task/t_5983e246. Date: 2026-12-31. Contract: ADR-0006 rules 1–7 (issaqua/eHermes@3d6685b, `docs/adr/ADR-0006-storage-and-acceptance-interfaces.md`). Mandatory prior reading: skill `erlang-otp29-mnesia-estate` (read in full before this design). Every design decision below traces to a numbered measured fact in §8; decisions that rest on analysis rather than measurement are labelled **[analysis]**.

Verification seam (D-058): this document hands to the acceptance leg (t_fdf417fb) and the independent verifier; the conformance test, not this document, is the deliverable.

---

## 1. Scope — parity surface → storage coverage

Parity scope is the principal's ruling (Marcus, 2026-12-31, verbatim): *"We want gateway, channels tools cron and kanban"* / *"Everything we are using today, we want to be able to use in the eHermes."* Enumerated from the estate service map (`business-process/ops/service-map/map.yaml` @ e7efdffb8ba5, consumers register lines 1049–1143), as tabulated in the architecture doc §2. This leg was checked against the ruling and is **not scoped narrower**: every named surface and every consumer row has a storage carrier below.

| Surface / consumer row | Storage carrier (tables) |
|---|---|
| gateway (main path, all personas; `con/hermes-main-path`) | `sessions`, `messages`, `gateway_status`, `telemetry` |
| aux lanes (`con/hermes-aux-routing`, `con/hermes-decision-model`) | lane tags on `messages.lane`; model registry config in `kv_config` |
| channels — telegram first (`con/telegram-notify`) | `claims` (update-id dedup), `sessions`, `messages` |
| tools — web research, image gen, arr skills (`con/hermes-web-research`, `con/hermes-image-gen`, `con/hermes-arr-skills`) | `telemetry`, `skill_usage`, `kv_config` (tool config); crawl/CDP state disposable, never persisted **[analysis: F-consumer contracts mark crawl state disposable]** |
| tools — kubectl/RBAC (`con/agent-rbac-sa`) | none in store (k8s-side RBAC unchanged) |
| cron | `jobs`, `claims` (per-home tick lock — architecture §4-D: "tick lock = store claim row") |
| kanban | `kanban_boards`, `kanban_cards`, `claims` (idempotency keys) |
| agent-loop state (architecture §4-A) | `telemetry`, `checkpoints` (batch resume), session lease state in `sessions` |
| memory / skills (architecture §4-I) | `memory`, `skill_usage` |
| config (`hermes_cli/config.py` equivalent) | `kv_config` (non-secret only — see §3.7) |
| fencing / durability infrastructure | `epoch_state`, `write_journal`, `mirror_state` |

Approvals (architecture §4-K): in-flight approvals are **process state, not store rows**; a restart drops them and the approval gate fails closed (deny). **[analysis]** — an approval that survives a restart unattended is a security regression; the fail-closed posture of the whole leg applies to itself.

## 2. Architecture placement

- Single door: only the `ehr_mnesia_sup` subtree touches Mnesia (architecture §4-G; upstream precedent `persistence_assembly.py`). No other module calls `mnesia:*`.
- Behaviour `ehermes_store` is typespec-gated; Dialyzer runs on its public API pre-merge (role practice C3).
- Subtree children: `ehr_store_txn` (transactional gate), `ehr_store_ids` (uuidv7 + hex), `ehr_store_claims`, `ehr_mirror_sup` → `ehr_mirror_worker` (Git mirror), `ehr_divergence` (digest sweep + alarm), `ehr_health_sup` (read-only probe cache — ADR-0006 rule 7).
- All estate tables: `disc_copies` on every cluster node, `accept_minority` left off. No quorum semantics are claimed or relied on (F10: no native quorum keys exist; the honest posture is all-configured-attached-or-refuse).
- ETS caches (usage cache, health cache) live outside Mnesia and are disposable.

## 3. Schema (v1)

Conventions: every global id is a 16-byte uuidv7 binary (§5). Every index declared below is **non-unique** (F12, ADR-0006 rules 4–5); uniqueness is enforced by `claims` rows written in the same transaction (F11). No DDL anywhere relies on a unique secondary index. Record shapes are design-level; the build leg fixes bytes.

### 3.1 `sessions` (floor)
```erlang
-record(session, {id :: id(),                    % uuidv7 binary
                  profile :: binary(),           % scope tag, never a global
                  persona :: binary(),
                  channel :: binary(),           % adapter id; <<>> = CLI/API
                  status :: active | closed | failed,
                  lease_node :: node(),          % owner gen_server node (ADR-0002 rule 2)
                  epoch :: non_neg_integer(),
                  version :: non_neg_integer(),  % CAS (F28)
                  created_ms :: integer(), updated_ms :: integer(),
                  meta :: map()}).               % binary-keyed only (F19)
```
Key: `id`. Indexes: none required (lookup by id; profile scans are index-free folds — estate rate is dozens of writes/day, F30).

### 3.2 `messages` (floor)
```erlang
-record(message, {session_id :: id(), seq :: non_neg_integer(),   % composite key
                  id :: id(),                  % global uuidv7 for cross-refs
                  role :: binary(),            % user|assistant|tool|system
                  lane :: main | {aux, binary()},  % con/hermes-aux-routing tags
                  content :: binary(),
                  tool_calls :: term(),        % typed terms, not JSON strings (arch §4-B)
                  usage :: map(),              % token counters
                  epoch :: non_neg_integer(), created_ms :: integer()}).
```
Key: `{session_id, seq}`. Index: `{messages_session, session_id, seq}` — **non-unique**. `seq` is allocated by the session-owner process (one gen_server per session, turn lease); on owner restart it is re-derived in-transaction as `max(seq)+1` under `write_lock` on the last row (claims/counter discipline, F11). Composite key gives per-session ordered reads with no secondary index at all.

### 3.3 `jobs` (floor — cron)
```erlang
-record(job, {id :: id(), name :: binary(), profile :: binary(),
              schedule :: term(),              % parsed cron spec + tz
              enabled :: boolean(),
              behaviour_mod :: atom(),         % ehermes_job implementation
              last_fire_ms :: integer(), next_fire_ms :: integer(),
              catchup :: term(),               % missed-runs state (arch §4-D)
              epoch :: non_neg_integer(), version :: non_neg_integer(),
              updated_ms :: integer()}).
```
Key: `id`. Uniqueness of `name` per profile: `claims` row `{cron, profile, name}` in the same transaction as creation/edit (F11, rule 4). CAS on `version` for schedule edits (F28: exactly one winner, one 409).

### 3.4 `kanban_boards` / `kanban_cards` (floor)
```erlang
-record(kanban_board, {id :: id(), slug :: binary(), name :: binary(),
                       status :: atom(), epoch :: non_neg_integer(),
                       created_ms :: integer(), updated_ms :: integer()}).
-record(kanban_card, {id :: id(), board_id :: id(), title :: binary(),
                      body :: binary(), assignee :: binary(),
                      status :: atom(), priority :: integer(),
                      parents :: [id()],       % task graph edges
                      created_by :: binary(), epoch :: non_neg_integer(),
                      version :: non_neg_integer(),
                      created_ms :: integer(), started_ms :: integer(),
                      completed_ms :: integer()}).
```
Keys: `id` / `id`. Indexes: `{cards_board, board_id, id}` and `{cards_status, status, id}` — both **non-unique** (rule 5). Board slug uniqueness: `claims` `{kanban, board, slug}` same transaction. Card status transitions are CAS on `version`. External idempotency keys (task re-creation safety): `claims` `{kanban, idem, key}` same transaction.

### 3.5 `claims` (floor — the uniqueness enforcer)
```erlang
-record(claim, {scope :: binary(), kind :: binary(), key :: binary(),  % tuple key {Scope,Kind,Key}
                claimant :: term(),        % node | {session, id} | {job, id}
                epoch :: non_neg_integer(), created_ms :: integer(),
                payload :: term()}).
```
Written **in the same transaction as the row it claims** (rule 4); a key collision aborts the whole transaction, which is the refusal mechanism. Measured: 0 duplicate ids across 40- and 200-way concurrent creates; an aborted transaction rolls the counter back — no holes, no duplicates (F11). Real users in v1: cron tick lock (one claim per home per tick), telegram update-id dedup (`{telegram, update, id}`), job-name/board-slug uniqueness, memory triple uniqueness (§3.10), batch idempotency.

### 3.6 `kv_config` (floor)
```erlang
-record(kv, {path :: binary(),               % e.g. <<"gateway/port">>, <<"model/registry">>
             value :: term(), updated_ms :: integer(), updated_by :: node()}).
```
Key: `path`. **Non-secret configuration only.** Secrets are fetched fail-closed from the scope envelope/environment (architecture §4-B, HX002 leak class ported): unsourced secret = error, never a default, never a store row. **[analysis + traced invariant]**

### 3.7 `epoch_state` (floor — the fence)
```erlang
-record(epoch_state, {key :: epoch,                    % single row
                      current_epoch :: non_neg_integer(),
                      floor_n :: pos_integer(),        % replica floor N (a floor rule, not a tunable)
                      configured :: [node()],          % membership as configured
                      last_fence_ms :: integer(), last_fence_reason :: binary(),
                      degraded :: boolean()}).         % set by divergence alarm, cleared by reconcile
```
Read **inside every write transaction** under `write_lock` (TB-3). It is the only Mnesia-side state; its durability comes from the Git mirror like every other row (a lost epoch row must not resurrect a stale epoch — reconciliation replays it from the mirror before writes re-open, §6.3).

### 3.8 `write_journal` (durability infrastructure — rule 6)
```erlang
-record(journal, {id :: id(),                    % uuidv7 → time-ordered by construction
                  table :: atom(), row_key :: term(),
                  epoch :: non_neg_integer(), node :: node(),
                  row_digest :: binary(),        % sha256 of canonical row form
                  committed_ms :: integer()}).
```
Append-only. Written **in the same transaction as the row it journals** — atomicity means an acked write is always journaled and a journaled write was always attempted in the same transaction (F27: kill-mid-write left 100/100 created, 0 duplicates, 0 torn rows). The journal is the reconciliation source of truth (F3: Mnesia's own view silently discards acked rows on convergence, so it cannot be the source).

### 3.9 `mirror_state` (durability infrastructure)
```erlang
-record(mirror_state, {scope :: binary(),        % one row per mirrored scope
                       last_journal_id :: id(), git_head :: binary(),
                       last_push_ms :: integer(), lag_rows :: non_neg_integer()}).
```
Updated by the mirror worker in its own transaction (TB-6). `lag_rows` is surfaced on the health endpoint.

### 3.10 Parity additions (traced, not optional)
- `telemetry` (arch §4-A "telemetry rows via store"): `-record(telemetry, {id, kind, session_id, node, epoch, counters :: map(), ts_ms})`. Key `id`; indexes `{tel_session, session_id}`, `{tel_kind, kind}` — non-unique. Append-only; compaction is v2.
- `checkpoints` (arch §4-A batch `--resume`): key `{run_id, item_idx}` composite; fields `status`, `result_digest`, `epoch`. No index needed.
- `memory` (arch §4-I "memory rows on store"): `-record(memory, {id, scope, kind, key, content, created_ms, updated_ms, epoch})`. Key `id`; index `{mem_scope, scope, kind}` — **non-unique**; uniqueness of the `(scope, kind, key)` triple via `claims` same transaction (F11).
- `skill_usage` (arch §4-I "usage rows on store"): key `id`; index `{skill_usage_name, skill, invoked_ms}` — non-unique.
- `gateway_status` (arch §4-C "status stamp = store row + health cache"): key `{profile}`; fields `stamp :: term()`, `node`, `updated_ms`. Single row per profile; CAS-free last-writer-wins is acceptable here (status is observability, not truth — health cache is the served copy).

**Index inventory (all non-unique, rule 5):** `messages_session`, `cards_board`, `cards_status`, `tel_session`, `tel_kind`, `mem_scope`, `skill_usage_name`. Uniqueness lives exclusively in `claims`.

## 4. Fail-closed write path (ADR-0006 rules 1–2)

The core measured fact (F1): with one live node left, Mnesia recomputes the commit set from ACTIVE copies, commits with `{atomic,1}`, and **there is no `{aborted,…}` term to catch** — the surviving minority accepts writes silently. Fail-closed is therefore *our* code, not Mnesia configuration and not caller pre-checks (rule 1: "Refusal is by the service, never by callers pre-checking").

### 4.1 The gate — one transaction, no external pre-check race
```erlang
write(Table, Key, Value) ->                       % ehermes_store facade
    Epoch = current_epoch_cached(),               % cached, re-read under lock in-txn
    mnesia:transaction(fun() ->
        %% 1. replica floor gate (rule 1) — F9: where_to_commit is readable
        %%    inside the write transaction and matched the out-of-txn value
        %%    in every bracketed sample; the gate is enforced in the same
        %%    transaction it protects.
        CommitSet = mnesia:table_info(Table, where_to_commit),
        Attached  = length(CommitSet),
        Active    = active_copy_count(Table),     % active_replicas-class key (F7 signal)
        case Attached >= Floor andalso Active >= Floor of
            false -> {error, {replicas_below_N, Attached, Active}};   % rule 1 shape
            true ->
                %% 2. epoch fence (rule 2) — TB-3: write_lock serialises
                %%    fence bumps against in-flight writes.
                #epoch_state{current_epoch = CE, degraded = Deg} =
                    mnesia:read({epoch_state, epoch}, write_lock),
                case Epoch =:= CE andalso not Deg of
                    false -> {error, epoch_fence};
                    true ->
                        %% 3. claims for uniqueness where required (rule 4, F11)
                        %% 4. row + journal row, atomically (TB-1)
                        mnesia:write(Row), mnesia:write(JournalRow),
                        {ok, CE}
                end
        end
    end)
```
Hard prohibitions, each traced: never gate on `majority` (F8: measured `false` at every phase, healthy and degraded alike); never watch only the configured membership list (F7: membership does not shrink when the cluster degrades — the degradation signal is *configured minus attached*); never treat `accept_minority` as a gate input (F16: the key is absent/exit-form on this build — two skill measurements disagree on its shape; the design depends only on `where_to_commit`/`where_to_write`/active-class keys that are measured working); never rely on Mnesia refusing anything on its own (F1).

`Floor` (N) is the estate replica floor — a floor rule, not a tunable (card body). With the estate's 3-node posture, N=2 means: two attached-and-active disc copies, else refuse.

### 4.2 Refusal semantics
- `{error, {replicas_below_N, Attached, Active}}` — caller retries or fails the turn; nothing is written, nothing is acked, no journal row exists.
- `{error, epoch_fence}` — the node's epoch is stale (it was fenced during degradation); the only exit is the reconcile procedure (§6.3), which mints a fresh epoch. A stale-epoch rejoin is **rejected, never merged** (rule 2) — this is the direct countermeasure to F2/F3/F4 (per-node write-set collapse, three different answers for one key with success statuses, double-allocated ids).
- Refusals are surfaced to the health endpoint's alarm state and to the agent turn (fail-closed: the turn reports storage unavailable; it does not proceed on a partial write).

### 4.3 Read path
Reads are not floored (a read from any attached replica is served; F2's "three different answers" is a *divergence* condition, detected by digests §6.1 and alarmed, not silently served as truth during `degraded=true`). CAS writes use `version` fields under `read_lock` (F28: exactly one `{version:2}` and one `{version_conflict}` for two concurrent PUTs at the same base version).

## 5. Global ids — uuidv7, hand-rolled (rule 3)

**Measured 2026-12-31 on the pinned build (probe `probe_uuidv7b.escript`):** the `uuid` module is **ABSENT** (`code:ensure_loaded(uuid)` fails; there is no stdlib v7 or v4 to call). The design therefore specifies the hand-rolled recipe the 2026-11-12 spike measured (F13), re-verified today:

```erlang
make_v7(Ts, <<R1:12, R2:62, _:6>>) ->
    <<Ts:48, 7:4, R1:12, 2:2, R2:62>>.             % Ts = os:system_time(milli_seconds)
mint_v7() -> make_v7(os:system_time(milli_seconds),
                     crypto:strong_rand_bytes(10)). % 16-byte binary
```
Measured: 0 duplicates across 2,000 tight-loop mints, ts-prefix non-decreasing, 16-byte binary, nibble-hex encodes cleanly (today); 0 collisions at n=5,000 with 3,187 ids minted inside one millisecond, lexical order == time order, mint cost ≈ 0.25 µs ≈ 0.1% of write p50 (2026-11-12) — cheap enough to mint on the hot path.

**Forbidden in the spec and in the suite's checks (rule 3):** hand-rolled *hex* monotonic ids. Measured trap (F14): a byte-per-byte routine compiles, runs, returns 16 characters and is **non-monotonic**, silently corrupting any digest or ordering built on it — test ordering, not just length. Ids are stored as 16-byte binaries; hex appears only at wire boundaries via the hand-rolled nibble routine (`base16` is absent, F19).

Partition safety: uuidv7's 62-bit random tail makes two-node same-millisecond minting collision-negligible (F13 measurements); the epoch fence (rule 2) handles the split-brain *write* problem, the id handles the *identity* problem. They are independent by design.

## 6. Durability = Git mirror; divergence alarm; reconciliation (rule 6)

### 6.1 Divergence alarm (v1 feature, not polish)
- **Health endpoint** served by `ehr_health_sup` from a cached snapshot only (rule 7: "reading cached state only"). The endpoint never calls `mnesia:table_info` itself; an internal poller refreshes the cache using only measured-working keys (F16 forbids `status`, `commit_count`, `accept_minority`, `{records,status}`; F15 forbids anything that can force-delete).
- Per-node payload: `epoch`, `floor_n`, `configured`, `attached`, `active`, **`where_to_write`, `where_to_commit`**, digest heads per table, `mirror` (`last_journal_id`, `git_head`, `lag_rows`), alarm list.
- Alarm conditions (floor; thresholds are tunables, alarm *existence* is not): (a) `configured minus attached` non-zero — F7's degradation signal; (b) cross-node row-digest mismatch; (c) `lag_rows` above threshold; (d) any write refusal rate above threshold.
- `where_to_read` is an **atom** on this build (F16) — comparison code must not `lists:member` it into a list.
- Digest sweep: periodic **read-only** transactional foldr per table; per-row digest = `sha256(term_to_binary({Key, canonical_value}))`; table digest = sha256 over key-sorted row-digest concatenation. `crypto:hash_final/1` returns raw bytes — hex-encode before comparing against any pin (role-practice trap). The sweep never uses `table_info(records,status)` (F15: that exit once force-deleted a healthy schema) and never writes.
- DOWN-detection lag is a substrate property, not a probe bug (F24: pod force-delete left no Mnesia DOWN at T+12 s — flannel keeps the socket half-open), so the alarm watches configured-minus-attached continuously rather than trusting DOWN events. `net_ticktime=1` is set for faster DOWN (F29: 163 ms at tick=1; the 103 s first pass was a probe artefact; same-host kills cannot rank tick settings and do not model a partition).

### 6.2 Git mirror (v1 feature)
- Every acked write is journaled in-transaction (§3.8). `ehr_mirror_worker` serialises journaled rows after `last_journal_id`, appends them to a per-scope Git repo on the durable NFS volume (`vol/hermes-data`, service map storage register), commits, and optionally pushes to the estate remote. Mirror state advances in its own transaction (TB-6).
- The mirror is **the** durability record (rule 6): a 201 means "a local majority took it", not "the estate has it" (F1/F3). Journal head vs mirror head (`lag_rows`) is the observable gap.
- Mirror failures never block writes (writes are already acked and journaled); they raise the lag alarm. **[analysis]** — blocking acked writes on Git availability would convert a durability system into an availability regression with no measured need.

### 6.3 Post-degradation reconciliation of acked writes (v1 feature)
Trigger: divergence alarm fired, or a fenced node rejoining. Procedure (operator/service-invoked, `ehr_store:reconcile(Scope)`):
1. **Fence**: bump `current_epoch` in `epoch_state` + journal the fence event (TB-5). The old epoch is dead; stale-epoch writes refuse (rule 2). The epoch row is mirrored, so a lost Mnesia copy cannot resurrect it stale.
2. **Enumerate**: read the write journal (and the Git mirror head) for acked writes at epochs ≥ the degraded window — the journal, never Mnesia's current view, is the source (F3: convergence silently discarded 6 acked rows, 218→217, with digests identical afterwards).
3. **Sweep**: per-node read-only digest sweep (§6.1) to classify each journaled row: present-and-matching / present-and-divergent / absent.
4. **Replay**: absent rows are re-written as normal writes under the fresh epoch through the same fail-closed gate (§4.1) — reconciliation never bypasses the floor.
5. **Resolve divergent rows**: alarm + operator decision. **Never auto-merge** (rule 2; F2: the same key returned three different answers with success statuses — a merge nobody chose is the failure mode being fenced).
6. **Record**: per-row reconciliation record (replayed / present / conflict) journaled; `degraded` flag cleared only when the sweep matches the mirror.
7. **Fallback when Mnesia-level repair is refused**: F6 measured `change_copy/2` unexported and `del_table_copy` answering `{aborted,{not_active,…}}`; the measured working convergence path is graceful stop-all then restart-all (F26: listeners up in 417 ms, 140/140 rows re-verified by sha256 in 798 ms). The runbook carries that procedure; `change_table_copy_type/3` is recorded as **untested** and is not a design dependency (§9).

## 7. Transaction boundaries (explicit)

| TB | Contents | Why |
|---|---|---|
| TB-1 | floor gate + epoch read (`write_lock`) + claims (where required) + row + journal row — one transaction | F9 (in-txn gate, no pre-check race); F11 (claims atomicity); F27 (kill-mid-write integrity); rule 4 |
| TB-2 | claims + claimed row, same transaction | rule 4; F11 (0 dup at 40/200-way; aborted txn rolls counter — no holes) |
| TB-3 | `epoch_state` read under `write_lock` inside TB-1 | serialises fence bumps vs in-flight writes; rule 2 |
| TB-4 | digest sweep: read-only foldr, zero writes, no `table_info(records,status)` | F15 (probe once deleted a healthy schema); rule 7 |
| TB-5 | fence bump + journal + reconcile records; operator-invoked | F2/F3/F4 (silent collapse, acked-loss, double-allocation); rule 2 |
| TB-6 | mirror worker: journal read → Git commit → `mirror_state` advance | rule 6; async, lag observable, never blocks acks |

No distributed transaction spans the Mnesia/Git boundary — the journal is the synchronous point, the mirror is eventually consistent with an observable lag.

## 8. Measured-facts ledger (decision → fact → source)

Sources: **[S-1112]** skill `erlang-otp29-mnesia-estate` (eLibrarian phase-0 spike, 2026-11-12, three BEAM nodes, OTP 29/erts-17.0.4); **[S-1118]** in-cluster k3s leg, 2026-11-18; **[P-1231]** probes run for this design on the pinned host build, 2026-12-31 (scripts under the profile scratch dir); **[CARD]** task card body floor rules.

| # | Fact | Source | Decision it drives |
|---|---|---|---|
| F1 | Surviving minority commits `{atomic,1}` silently; no `{aborted}` term to catch | S-1112 (twodown.txt) | §4.1: gate is service code; rule 1 |
| F2 | Rejoin collapses every write set to `[self]`; one key, three answers, all success statuses | S-1112 (partition note) | §4.2 epoch-fence refusal; §6.3 step 5 never-auto-merge; rule 2 |
| F3 | Convergence silently discarded 6 acked rows (218→217, digests identical after) | S-1112 | §3.8 journal is reconciliation source; §6.3 step 2 |
| F4 | Rejoin double-allocated ids 1–5, 5/5 collision, both accepted | S-1112 | §5 uuidv7 + claims; rule 3 |
| F5 | Mesh recovered in 203 ms while write sets stayed per-node past 150 s; only stop-all/boot-all converged | S-1112 | §6.3 step 7 fallback; health endpoint watches write sets, not mesh |
| F6 | `change_copy/2` unexported; `del_table_copy` `{aborted,{not_active,…}}` | S-1112 | §6.3 step 7; no repair-API dependency |
| F7 | Membership config does not shrink; commit set does — degradation = configured minus attached | S-1112 | §6.1 alarm (a); §4.1 gate inputs |
| F8 | `majority` measured `false` at every phase | S-1112 | §4.1 prohibition |
| F9 | `table_info(where_to_commit)` readable inside the write txn, matched out-of-txn in every bracketed sample | S-1112 | §4.1 in-transaction gate; TB-1/TB-3 |
| F10 | No `read_quorum`/`write_quorum` keys; honest posture = all configured attached or refuse | S-1112 | §2 `disc_copies`-all-nodes posture; no quorum claims |
| F11 | 0 duplicate ids at 40-/200-way concurrent creates; aborted txn rolls counter back | S-1112 | §3.5 claims; TB-2; counter allocation |
| F12 | Secondary indexes are not unique on this build | S-1112 | §3 index inventory; rule 5 |
| F13 | uuidv7 recipe: 0 collisions n=5,000 (3,187/ms burst), lexical==time order, ≈0.25 µs; `uuid` module ABSENT; recipe re-verified 0 dup n=2,000, ts-monotonic, 16-byte | S-1112 + P-1231 | §5 hand-rolled v7; rule 3 |
| F14 | Hand-rolled byte-per-byte hex ids compile, run, are non-monotonic | S-1112 | §5 prohibition; suite checks ordering |
| F15 | `table_info(records,status)` exits → staged probe force-deleted a healthy schema | S-1112 | §6.1 sweep restrictions; rule 7; TB-4 |
| F16 | `status`/`commit_count`/`accept_minority`/`{records,status}` keys absent or exit; `where_to_read` is an atom | S-1112 | §4.1 gate inputs; §6.1 payload handling |
| F17 | `function_exported` returns false for unloaded modules — never conclude absence from it | S-1112 | build-leg probe discipline (§10) |
| F18 | `gen_tcp:recv` einval-broken on host build; works in `erlang:29-alpine` image | S-1112 + S-1118 | §10 passive-listener pattern; per-image packaging probes |
| F19 | `base16` absent; `json:encode` returns iodata and crashes on non-binary map keys | S-1112 | §5 hex at wire boundary; §3 binary-keyed maps only |
| F20 | `set -u` + `env.sh`: unbound `LD_LIBRARY_PATH` kills the source silently; export first | S-1112 | §10 activation recipe |
| F21 | StatefulSet Mnesia boot needs `podManagementPolicy: Parallel` + headless `publishNotReadyAddresses: true`; node identity = ordinal FQDN (pod IPs moved .253→.254→.3.2) | S-1118 | §10 in-cluster leg |
| F22 | StatefulSets need a grant not held by default (`auth can-i create statefulsets` = no, pre-delta-8) | S-1118 | §10: in-cluster leg is grant-gated; bare-pod fallback exists |
| F23 | Flat `schema.DAT`; `mnesia:start()` on empty dir returns ok with NO schema; `create_schema` on existing returns `{error,{Node,{already_exists,Node}}}`; never force-delete | S-1118 | §10 boot detection is read-only `filelib:is_file` |
| F24 | Pod force-delete: no Mnesia DOWN at T+12 s (half-open socket) | S-1118 | §6.1 alarm watches configured-minus-attached, not DOWN events |
| F25 | Disc copy restarted after outage returned rows byte-identical — in that scenario only | S-1118 | §9: not generalised before partition legs |
| F26 | stop-all→restart-all: listeners 417 ms; 140/140 rows sha256-verified 798 ms | S-1112 | §6.3 step 7 runbook |
| F27 | Kill-mid-write: 100/100 created, 0 dup ids, 0 torn rows, 0 lost | S-1112 | TB-1 atomicity claim |
| F28 | CAS: exactly one `{version:2}` + one `{version_conflict}` at same base version | S-1112 | §3.3/§3.4 version fields; §4.3 |
| F29 | `net_ticktime=1` → DOWN in 163 ms; 103 s first pass = probe artefact; same-host kill cannot rank tick | S-1112 | §6.1 tick setting + caveat |
| F30 | Throughput headroom 3–4 orders over estate rate; latency perception is the binding constraint | S-1112 | §2 ETS caches; §6.2 mirror async (no sync latency added) |
| F31 | `lists:zip/2` with unequal lengths raises `function_clause` on this build (equal lengths fine) | P-1231 | build-leg: pairwise checks via sort/helper, not zip (recorded in role-practice) |
| F32 | No host network privilege: real partition uncuttable here; `erlang:disconnect_node/1` sticks (`dist_auto_connect` never) | S-1112 | §9: simulated DOWN-split only; real partition = k3s NetworkPolicy route |

## 9. Honest status — what is NOT measured (and not depended on)

- **Real network partition** (2-vs-1 with the socket up): impossible on this host (F32); the epoch fence covers split-brain semantics by construction but is untested against a real partition. Cheapest measured route: k3s NetworkPolicy cutting distributed ports between pods (no host root needed). The acceptance leg's chaos/malice family runs in the external separate surface (ADR-0006).
- **`change_table_copy_type/3`** as a degraded-copy repair: untested; not a design dependency (F6).
- **Resync mechanism** after a dead copy returns: inferred from sizes/digests; no Mnesia synchronisation log line was captured (S-1112).
- **Digest-sweep cost at estate scale**: read-only foldr; unmeasured at scale — headroom (F30) makes this low-risk, and the sweep runs off the hot path.
- **Git mirror under NFS**: commit/push latency and failure modes unmeasured on `vol/hermes-data`; the lag alarm covers the observable gap; the runbook must rehearse push failure before go-live.
- **F25 generalisation**: byte-identical restore held in one measured scenario; reconciliation exists precisely because it may not hold.

## 10. Host-build and in-cluster design constraints

**Host build (measured traps the design routes around):**
- OTP 29 rootless at `/opt/data/erlang`; activate `. /opt/data/erlang/env.sh` — **`otp/activate.sh` does not exist**; under `set -u`, `export LD_LIBRARY_PATH` **before** sourcing (F20: the unbound-variable abort kills the source and the system erl then loads OTP-29 beams with `{undef}` that looks like a code bug).
- `gen_tcp:recv` broken on the host build (F18) → **passive-listener pattern** for all ingress: accept in a loop, `controlling_process` to the owner, `inet:setopts([{active, true}])`, then receive `{tcp, Sock, Binary}`. The HTTP ingress (ranch-class) is active-mode based and compatible; no module may call `gen_tcp:recv` directly. In-image (`erlang:29-alpine`) `recv` works — the break is host-build-specific; **probe packaging per image** (F18, DEP-001 lesson).
- `base16` absent → hand-rolled nibble hex (F19); `json:encode` returns iodata and crashes on non-binary map keys → normalise binary-keyed maps at one boundary, `iolist_to_binary` at the wire (F19).
- Readiness/health probes are read-only and schema-mutating code paths do not exist in the probe subtree (F15, rule 7). Boot detection is a read-only `filelib:is_file(Dir/schema.DAT)` check; `create_schema` runs only as an explicit first-boot service step on a fresh dir, and `create_schema` on an existing schema returns `{error,{Node,{already_exists,Node}}}` — node on the OUTSIDE (F23). Never force-delete.
- Probe/code-introspection discipline: `function_exported` lies for unloaded modules (F17) — `code:ensure_loaded` first or read `{undef}`; `lists:zip` unequal-length raises (F31); time atoms are plural (`milli_seconds`); escript args arrive as charlists; non-ASCII literals truncate to low bytes — hex-escape them.

**In-cluster leg (k3s StatefulSets, measured 2026-11-18):**
- `podManagementPolicy: Parallel` (OrderedReady deadlocks against a peer-wait boot) + headless Service `publishNotReadyAddresses: true` (CoreDNS serves per-pod records only for Ready pods — NXDOMAIN until Ready while distribution listeners are already open; chicken-and-egg kills dist boot) (F21).
- Node identity = ordinal FQDN (`ehermes-N@sts-N.sts.ns.svc.cluster.local`), never pod IP (F21).
- StatefulSets require a grant not held by default (F22); the bare-pod recipe (pods/PVCs/services in ns/test) is the measured fallback when the grant is absent.
- DOWN-detection lag is a substrate property (F24) — the alarm design (§6.1) assumes no timely DOWN.

## 11. Interface surface handed to the build and acceptance legs

`ehermes_store` behaviour (typespec-gated, Dialyzer-clean pre-merge):
```erlang
-callback write(Table, Key, Value) -> {ok, non_neg_integer()}
        | {error, {replicas_below_N, non_neg_integer(), non_neg_integer()}}
        | {error, epoch_fence}.                       % rule 1 shapes
-callback read(Table, Key) -> {ok, term()} | not_found.
-callback read_modify_write(Table, Key, Fun) -> {ok, term()} | {error, version_conflict}.
-callback claim(Scope, Kind, Key, Claimant) -> ok | {error, already_claimed}.
-callback new_id() -> id().                           % uuidv7 binary (§5)
-callback digest_sweep(Table) -> {ok, binary()} | {error, term()}.  % read-only (TB-4)
-callback health_snapshot() -> map().                 % read-only cache (rule 7)
-callback fence(Reason) -> {ok, non_neg_integer()}.   % operator (§6.3 step 1)
-callback reconcile(Scope) -> {ok, term()} | {error, term()}.  % operator (§6.3)
```
Acceptance-leg check families map to ADR-0006 rules: fail-closed refusal under replicas < N and epoch-fence rejection on stale-epoch rejoin (rules 1–2); uuidv7 monotonicity/partition safety + claims same-transaction (rules 3–4); read-only probes under load (rule 7); no unique-secondary-index DDL anywhere in the tree (rule 5). The suite derives checks from this document and the ADR, never from builder-reported behaviour (D-058).

Implementation modules carry the DCS-R1-UNRATIFIED marker per ADR-0005 rule 2 (council due 2027-01-02).