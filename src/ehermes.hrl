-ifndef(EHERMES_HRL).
-define(EHERMES_HRL, true).

-record(session, {id, profile, persona, channel, status, lease_node,
                  epoch, version, created_ms, updated_ms, meta}).
-record(message, {session_id, seq, id, role, lane, content, tool_calls,
                  usage, epoch, created_ms}).
-record(job, {id, name, profile, schedule, enabled, behaviour_mod,
              last_fire_ms, next_fire_ms, catchup, epoch, version,
              updated_ms}).
-record(kanban_board, {id, slug, name, status, epoch, created_ms,
                       updated_ms}).
-record(kanban_card, {id, board_id, title, body, assignee, status,
                      priority, parents, created_by, epoch, version,
                      created_ms, started_ms, completed_ms}).
-record(claim, {scope, kind, key, claimant, epoch, created_ms, payload}).
-record(kv, {path, value, updated_ms, updated_by}).
-record(epoch_state, {key, current_epoch, floor_n, configured,
                      last_fence_ms, last_fence_reason, degraded}).
-record(journal, {id, table, row_key, epoch, node, row_digest,
                  committed_ms}).
-record(mirror_state, {scope, last_journal_id, git_head, last_push_ms,
                       lag_rows}).
-record(telemetry, {id, kind, session_id, node, epoch, counters, ts_ms}).
-record(checkpoint, {run_id, item_idx, status, result_digest, epoch}).
-record(memory, {id, scope, kind, key, content, created_ms, updated_ms,
                 epoch}).
-record(skill_usage, {id, skill, invoked_ms, outcome, epoch}).
-record(gateway_status, {profile, stamp, node, updated_ms}).
%% CHG-2026-1217-02 fold (ADR-0007 §3): dispatch-side infra-failure
%% accounting surfaces. Shapes are spec-frozen; writes ride the ADR-0006
%% journal path unchanged.
-record(kanban_run, {id, card_id, outcome, claimant, claim_lock, error_text,
                      fingerprint, infrastructure, infra_signature,
                      started_ms, ended_ms, epoch}).
-record(kanban_event, {id, card_id, board_id, kind, outcome, error_text,
                        fingerprint, infrastructure, infra_signature,
                        infra_ordinal, sticky, payload, created_ms, epoch}).

-endif.