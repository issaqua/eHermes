#!/usr/bin/env bash
# ACC-EHERMES-001 r1 — deterministic acceptance-suite runner.
# Suite authored by quality-engineer@task/t_fdf417fb, red-from-birth by design
# (org:D-146 TDD inversion; org:D-058 maker != verifier). Builder may not
# modify these bytes; any edit needs a quality-lane edit row with cause and a
# re-issue at r2 with a fresh pin (silent re-pin forbidden).
set -u

SUITE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SUITE_DIR/../.." && pwd)"
PINS="$SUITE_DIR/pins.txt"
CHECKS="$SUITE_DIR/checks.tsv"
DYN_ESCRIPT="$SUITE_DIR/dynamic/store_contract.escript"

MODE="full"
RESULTS=""
case "${1:-}" in
  --gate0-only) MODE="gate0" ;;
  --dynamic-only) MODE="dynamic" ;;
  --prove-red) exec "$SUITE_DIR/prove_red.sh" ;;
  "") ;;
  *) RESULTS="$1" ;;
esac
# mode flags take the results path as $2 (prove_red demo C passes one)
if [ "$MODE" != "full" ] && [ -n "${2:-}" ]; then RESULTS="$2"; fi
# results never land beside the pinned authoring bytes (pitfall: an in-place run
# corrupts the very bytes gate-0 pins) — default to the session scratch dir.
if [ -z "$RESULTS" ]; then
  if [ "$MODE" = "dynamic" ]; then RESULTS="$(mktemp -t acc-ehermes-001-dyn-XXXXXX.tsv)"; else
  RESULTS="${TMPDIR:-/tmp}/acc-ehermes-001-results-$(date -u +%Y%m%dT%H%M%SZ).tsv"; fi
fi
: > "$RESULTS"

. "$SUITE_DIR/verdict.sh"

emit() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$RESULTS"; }
fam() { awk -F'\t' -v id="$1" '$1 == id {print $2}' "$CHECKS"; }

# ---------------- GATE-0: digest pair (cite-time vs run-time) ----------------
gate0() {
  if [ ! -f "$PINS" ]; then
    emit GATE-0 "$(fam GATE-0)" FAIL "pins.txt absent — suite not pinned at authoring"
    return 1
  fi
  local r
  r=$(gate0_verify "$PINS" "$REPO_ROOT")
  if [ "$r" = "ok" ]; then
    emit GATE-0 "$(fam GATE-0)" PASS "cite-time sha == run-time sha for all pinned files"
    return 0
  fi
  emit GATE-0 "$(fam GATE-0)" FAIL "$r — suite bytes moved without a quality-lane edit"
  return 1
}

if ! gate0; then
  V=$(compute_verdict "$RESULTS")
  echo "GATE-0 FAIL: ${V}" >&2
  echo "results: $RESULTS"
  exit 1
fi
[ "$MODE" = "gate0" ] && { echo "gate0 ok; verdict $(compute_verdict "$RESULTS")"; exit 0; }

# ---------------- static checks ----------------
has_src() { [ -d "$REPO_ROOT/src" ] && [ -n "$(ls -A "$REPO_ROOT/src" 2>/dev/null)" ]; }

st_nb1() {
  local n
  n=$(find "$REPO_ROOT" -name '*.py' -not -path '*/.git/*' | wc -l | tr -d ' ')
  if [ "$n" = "0" ]; then emit NB-1 "$(fam NB-1)" PASS "zero .py files in tree"; else
    emit NB-1 "$(fam NB-1)" FAIL "$n .py files present"; fi
}
st_nb2() {
  local hits
  hits=$(grep -rnIE '(^|[;&|(=][[:space:]]*)python[0-9.]*([[:space:]]|$)' \
    --include='*.sh' --include='*.yml' --include='*.yaml' --include='Makefile*' \
    "$REPO_ROOT/scripts" "$REPO_ROOT/ci" "$REPO_ROOT/.github" "$REPO_ROOT/test" "$REPO_ROOT/qa" 2>/dev/null)
  if [ -z "$hits" ]; then emit NB-2 "$(fam NB-2)" PASS "no Python invocation in build/test/CI/qa scripts"; else
    emit NB-2 "$(fam NB-2)" FAIL "Python invocation found: $hits"; fi
}
st_nb3() {
  local gate
  gate=$(find "$REPO_ROOT/scripts" "$REPO_ROOT/ci" "$REPO_ROOT/.github" -maxdepth 3 \
    \( -iname '*no*python*' \) -type f 2>/dev/null | head -1)
  if [ -z "$gate" ]; then
    emit NB-3 "$(fam NB-3)" FAIL "build-leg no-Python pipeline gate absent (pre-build tree); acceptance re-run impossible"
  elif [ -x "$gate" ] || [[ "$gate" == *.sh ]]; then
    if bash "$gate" >/dev/null 2>&1; then
      emit NB-3 "$(fam NB-3)" PASS "re-ran build-leg gate $gate independently (D-058)"
    else
      emit NB-3 "$(fam NB-3)" FAIL "build-leg gate $gate reports failure on independent re-run"
    fi
  else
    emit NB-3 "$(fam NB-3)" FAIL "gate $gate not executable"
  fi
}
st_ts1() {
  if [ -f "$REPO_ROOT/src/ehermes_app.erl" ] && { [ -f "$REPO_ROOT/relx.config" ] || [ -f "$REPO_ROOT/sys.config" ] || [ -d "$REPO_ROOT/rel" ]; }; then
    emit TS-1 "$(fam TS-1)" PASS "ehermes_app + release assembly present"
  else
    emit TS-1 "$(fam TS-1)" FAIL "src/ehermes_app.erl or release assembly (relx/sys.config/rel) absent"
  fi
}
st_ts2() {
  if [ -f "$REPO_ROOT/src/ehr_root_sup.erl" ] && grep -q 'strategy(one_for_one)' "$REPO_ROOT/src/ehr_root_sup.erl"; then
    emit TS-2 "$(fam TS-2)" PASS "ehr_root_sup declares strategy(one_for_one)"
  else
    emit TS-2 "$(fam TS-2)" FAIL "ehr_root_sup with strategy(one_for_one) absent"
  fi
}
SUBTREE_IDS="ehr_mnesia_sup ehr_config_sup ehr_model_sup ehr_session_sup ehr_tool_sup ehr_gateway_sup ehr_cron_sup ehr_kanban_sup ehr_skills_sup ehr_health_sup"
st_ts3() {
  local missing="" m
  for m in $SUBTREE_IDS; do
    [ -f "$REPO_ROOT/src/$m.erl" ] || missing="$missing $m"
  done
  if [ -z "$missing" ]; then emit TS-3 "$(fam TS-3)" PASS "all ten named subtrees present"; else
    emit TS-3 "$(fam TS-3)" FAIL "missing subtree modules:$missing"; fi
}
st_ts4() {
  local f="$REPO_ROOT/src/ehr_session_sup.erl"
  if [ -f "$f" ] && grep -q 'simple_one_for_one' "$f" && grep -q 'temporary' "$f"; then
    emit TS-4 "$(fam TS-4)" PASS "ehr_session_sup: simple_one_for_one + temporary children"
  else
    emit TS-4 "$(fam TS-4)" FAIL "ehr_session_sup simple_one_for_one/temporary absent"
  fi
}
# $1 behaviour module, $2.. callbacks as name/arity
st_bc() {
  local id="$1" b="$2"; shift 2
  local missing="" cb
  if ! has_src; then
    emit "$id" "$(fam "$id")" FAIL "no src tree to scan (pre-build)"
    return
  fi
  for cb in "$@"; do
    local f="${cb%%/*}"
    grep -rqE -- "-callback[[:space:]]+$f\(|-export\(\[[^]]*$f/" "$REPO_ROOT/src" 2>/dev/null || missing="$missing $cb"
  done
  if [ -z "$missing" ]; then
    emit "$id" "$(fam "$id")" PASS "behaviour $b callbacks present:$*"
  else
    emit "$id" "$(fam "$id")" FAIL "behaviour $b missing callbacks:$missing"
  fi
}
st_bc7() {
  if ! has_src; then emit BC-7 "$(fam BC-7)" FAIL "no src tree to scan (pre-build)"; return; fi
  local extra
  extra=$(grep -rhoE -- '-behaviour\(([a-z_0-9]+)\)' "$REPO_ROOT/src" 2>/dev/null | sort -u |
    sed 's/-behaviour(//;s/)//' |
    grep -vE '^(ehermes_tool|ehermes_channel|ehermes_model|ehermes_store|ehermes_job|ehermes_plugin|gen_server|gen_statem|gen_event|supervisor|application|crypto|hash)$')
  if [ -z "$extra" ]; then emit BC-7 "$(fam BC-7)" PASS "no seventh extension point beyond the six behaviours"; else
    emit BC-7 "$(fam BC-7)" FAIL "behaviour(s) beyond the six without an ADR:$extra"; fi
}
st_ui2() {
  if ! has_src; then emit UI-2 "$(fam UI-2)" FAIL "no src tree to scan (pre-build)"; return; fi
  local hits
  hits=$(grep -rnE 'integer_to_list\([^)]*,[[:space:]]*16\)' "$REPO_ROOT/src" 2>/dev/null)
  if [ -z "$hits" ]; then emit UI-2 "$(fam UI-2)" PASS "no hand-rolled hex monotonic id generator"; else
    emit UI-2 "$(fam UI-2)" FAIL "hand-rolled hex id pattern (forbidden by ADR-0006 rule 3): $hits"; fi
}
TABLES="sessions messages jobs kanban_boards kanban_cards claims kv_config epoch_state"
st_ct2() {
  if ! has_src; then emit CT-2 "$(fam CT-2)" FAIL "no schema in tree (pre-build)"; return; fi
  local missing="" t
  for t in $TABLES; do
    grep -rq "$t" "$REPO_ROOT/src" 2>/dev/null || missing="$missing $t"
  done
  if [ -z "$missing" ]; then emit CT-2 "$(fam CT-2)" PASS "v1 table floor present (8 tables)"; else
    emit CT-2 "$(fam CT-2)" FAIL "v1 table floor missing:$missing"; fi
}
st_ct3() {
  if ! has_src; then emit CT-3 "$(fam CT-3)" FAIL "no schema to scan (pre-build)"; return; fi
  local hits
  hits=$(grep -rnE 'unique_index|add_table_index\([^)]*unique|\{[[:space:]]*unique' "$REPO_ROOT/src" 2>/dev/null)
  if [ -z "$hits" ]; then emit CT-3 "$(fam CT-3)" PASS "no unique secondary index in DDL"; else
    emit CT-3 "$(fam CT-3)" FAIL "unique secondary index found (forbidden by ADR-0006 rule 4): $hits"; fi
}
PARITY_MAP="$REPO_ROOT/docs/architecture/parity-map.md"
st_pm1() {
  if [ ! -f "$PARITY_MAP" ]; then
    emit PM-1 "$(fam PM-1)" FAIL "parity-map artifact absent (docs/architecture/parity-map.md)"
  elif grep -q 'convert' "$PARITY_MAP" && grep -q 'change' "$PARITY_MAP"; then
    emit PM-1 "$(fam PM-1)" PASS "parity-map present, names convert/change dispositions"
  else
    emit PM-1 "$(fam PM-1)" FAIL "parity-map present but lacks convert/change rows"
  fi
}
st_pm2() {
  if [ ! -f "$PARITY_MAP" ]; then
    emit PM-2 "$(fam PM-2)" FAIL "parity-map absent — escalate rows cannot be labelled expected-red"
  elif grep -qiE 'expected[-_ ]?red|EXPECTED-RED' "$PARITY_MAP"; then
    emit PM-2 "$(fam PM-2)" PASS "escalate rows labelled expected-red (ADR-0004 rule 4)"
  else
    emit PM-2 "$(fam PM-2)" FAIL "escalate rows not labelled expected-red — silent-drop risk"
  fi
}
CON_IDS="con/hermes-main-path con/hermes-aux-routing con/hermes-decision-model con/hermes-web-research con/hermes-image-gen con/hermes-arr-skills con/agent-rbac-sa con/telegram-notify"
st_pm3() {
  if [ ! -f "$PARITY_MAP" ]; then
    emit PM-3 "$(fam PM-3)" FAIL "parity-map absent — service-map consumer coverage unverifiable"
    return
  fi
  local missing="" c
  for c in $CON_IDS; do
    grep -q "$c" "$PARITY_MAP" || missing="$missing $c"
  done
  if [ -z "$missing" ]; then emit PM-3 "$(fam PM-3)" PASS "all 8 service-map consumer rows covered"; else
    emit PM-3 "$(fam PM-3)" FAIL "consumer rows missing from parity-map:$missing"; fi
}
st_dcs1() {
  if [ ! -f "$PARITY_MAP" ]; then
    emit DCS-1 "$(fam DCS-1)" FAIL "parity-map absent — DCS-R1-UNRATIFIED markers unverifiable"
    return
  fi
  local marked mods
  marked=$(grep -c 'DCS-R1-UNRATIFIED' "$PARITY_MAP" || true)
  if has_src; then mods=$(find "$REPO_ROOT/src" -name '*.erl' | wc -l | tr -d ' '); else mods=0; fi
  if [ "$mods" -gt 0 ] && [ "$marked" -ge "$mods" ]; then
    emit DCS-1 "$(fam DCS-1)" PASS "DCS-R1-UNRATIFIED marker on $marked rows >= $mods modules"
  else
    emit DCS-1 "$(fam DCS-1)" FAIL "marker count $marked < module count $mods (or no modules yet)"
  fi
}
st_dcs2() {
  # boundary = the deterministic suite never SOURCES or INVOKES the external
  # chaos/malice surface (EXT-1's path constant is a citation for existence
  # checking, not execution — MANIFEST rule 1).
  local hits
  hits=$(grep -nE '(bash|sh|source|exec)[[:space:]]+[^#]*run_external' "$SUITE_DIR/run_suite.sh" "$SUITE_DIR/verdict.sh" "$SUITE_DIR/prove_red.sh" "$DYN_ESCRIPT" "$CHECKS" 2>/dev/null)
  if [ -z "$hits" ]; then
    emit DCS-2 "$(fam DCS-2)" PASS "deterministic suite never sources/invokes the external chaos/malice surface"
  else
    emit DCS-2 "$(fam DCS-2)" FAIL "deterministic suite invokes external surface: $hits"
  fi
}
st_ext1() {
  local M="$REPO_ROOT/qa/EXTERNAL-CHAOS-MALICE"
  if [ -f "$M/MANIFEST.md" ] && [ -f "$M/run_external.sh" ] &&
     grep -qi 'chaos' "$M/MANIFEST.md" && grep -qi 'malice' "$M/MANIFEST.md"; then
    emit EXT-1 "$(fam EXT-1)" PASS "external chaos+malice surface present, separate runner, cited not embedded"
  else
    emit EXT-1 "$(fam EXT-1)" FAIL "external chaos/malice surface incomplete"
  fi
}

# ---------------- dynamic checks (contract: ADR-0006 names + suite README hooks) ----------------
DYN_IDS="TS-DYN FW-1 FW-2 UI-1 CT-1 RP-1 RP-2"
run_dynamic() {
  local node="${EHERMES_NODE_URL:-}"
  if [ -z "$node" ]; then
    local id
    for id in $DYN_IDS; do
      emit "$id" "$(fam "$id")" FAIL "dynamic contract unreachable: EHERMES_NODE_URL unset / no running ehermes node (pre-build tree)"
    done
    return
  fi
  local out
  out=$(escript "$DYN_ESCRIPT" "$node" 2>/dev/null)
  if [ -z "$out" ]; then
    local id
    for id in $DYN_IDS; do
      emit "$id" "$(fam "$id")" FAIL "dynamic escript produced no rows (node $node unreachable or harness broken)"
    done
    return
  fi
  local id status detail
  while IFS=$'\t' read -r id _ status detail; do
    [ -n "$id" ] && emit "$id" "$(fam "$id")" "$status" "$detail"
  done <<< "$out"
  # any dynamic id the escript did not report = FAIL (harness divergence is a finding)
  for id in $DYN_IDS; do
    grep -q "^$id"$'\t' "$RESULTS" || emit "$id" "$(fam "$id")" FAIL "dynamic harness did not report $id (contract divergence — change request, not local fix)"
  done
}
if [ "$MODE" = "dynamic" ]; then run_dynamic; else
  st_nb1; st_nb2; st_nb3
  st_ts1; st_ts2; st_ts3; st_ts4
  st_bc BC-1 ehermes_tool schema/0 execute/2 check/0
  st_bc BC-2 ehermes_channel connect/1 handle_in/2 send/2
  st_bc BC-3 ehermes_model chat/2
  st_bc BC-4 ehermes_store write/3 read/2 claim/4 health_snapshot/0
  st_bc BC-5 ehermes_job run/1 schedule/0
  st_bc BC-6 ehermes_plugin register/1
  st_bc7; st_ui2; st_ct2; st_ct3
  st_pm1; st_pm2; st_pm3; st_dcs1; st_dcs2; st_ext1
  run_dynamic
fi

V=$(compute_verdict "$RESULTS")
echo "ACC-EHERMES-001 r2 verdict: $V"
echo "results: $RESULTS"
[ "${V%%|*}" = "PASS" ] && exit 0 || exit 1
