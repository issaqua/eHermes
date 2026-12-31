#!/usr/bin/env bash
# ACC-EHERMES-001 r1 — prove-red self-test. Red-from-birth must be ACTIVE, not
# assumed (role-practice): three side-effect-free demonstrations that the suite
# and its verdict formula fail CORRECTLY. Exits 0 iff every broken input
# flipped the verdict as expected; a broken input that did NOT flip means the
# suite cannot fail correctly -> exit 1.
# Shared formula: verdict.sh compute_verdict (demo and official run share ONE
# formula — no demo/production divergence).
set -u

SUITE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SUITE_DIR/verdict.sh"

FAILURES=0
note() { printf '%s\n' "$*"; }

# ---- Demo A: verdict formula flips PASS -> FAIL on one broken check -------
A=$(mktemp -t acc-prove-a-XXXXXX.tsv)
printf 'X-CTRL\tctrl\tPASS\tcontrol row intact\n' > "$A"
VA=$(compute_verdict "$A")
case "$VA" in PASS*) note "demo A1: intact control -> PASS  [ok]";;
                  *) note "demo A1: intact control -> $VA  [BROKEN formula]"; FAILURES=$((FAILURES+1));; esac
printf 'X-BROKEN\tsynthetic\tFAIL\tbroken check injected\n' >> "$A"
VA=$(compute_verdict "$A")
case "$VA" in FAIL*) note "demo A2: one broken check -> FAIL  [ok — verdict is not stuck]";;
                 *) note "demo A2: one broken check -> $VA  [BROKEN formula]"; FAILURES=$((FAILURES+1));; esac

# ---- Demo B: tampered digest pin -> GATE-0 digest-mismatch FAIL ------------
B=$(mktemp -d -t acc-prove-b-XXXXXX)
REPO_ROOT="$(cd "$SUITE_DIR/../.." && pwd)"
sed 's/^[0-9a-f]\{64\}/0000000000000000000000000000000000000000000000000000000000000000/' \
  "$SUITE_DIR/pins.txt" | grep -m1 '^[0-9a-f]' > "$B/tampered-line.txt"
head -1 "$B/tampered-line.txt" > "$B/tampered.txt"
# full pins file with the FIRST digest row zeroed:
grep -v '^#' "$SUITE_DIR/pins.txt" | grep -v '^$' | head -1 |
  sed 's/^[0-9a-f]\{64\}/0000000000000000000000000000000000000000000000000000000000000000/' > "$B/first.txt"
{ grep '^#' "$SUITE_DIR/pins.txt"; cat "$B/first.txt"; grep -v '^#' "$SUITE_DIR/pins.txt" | grep -v '^$' | tail -n +2; } > "$B/pins-tampered.txt"
RB=$(gate0_verify "$B/pins-tampered.txt" "$REPO_ROOT")
case "$RB" in
  fail*digest\ mismatch*) note "demo B: tampered pin -> GATE-0 FAIL digest mismatch  [ok]";;
  fail*) note "demo B: tampered pin -> $RB  [accepted — gate fails, wrong reason checked]";;
  ok) note "demo B: tampered pin -> gate0 PASSED  [BROKEN — gate cannot fail correctly]"; FAILURES=$((FAILURES+1));;
esac

# ---- Demo C: dead dynamic endpoint -> dynamic rows FAIL --------------------
C=$(mktemp -t acc-prove-c-XXXXXX.tsv)
if EHERMES_NODE_URL="deadcheck@127.0.0.1" "$SUITE_DIR/run_suite.sh" --dynamic-only "$C" > "$C.out" 2>&1; then
  note "demo C: dead node -> suite PASSED  [BROKEN — dynamic checks cannot fail correctly]"; FAILURES=$((FAILURES+1))
else
  NDYN=$(awk -F'\t' '$1 ~ /^(TS-DYN|FW-1|FW-2|UI-1|CT-1|RP-1|RP-2)$/ && $3 == "FAIL"' "$C" | wc -l | tr -d ' ')
  if [ "$NDYN" = "7" ]; then
    note "demo C: dead node -> 7/7 dynamic rows FAIL  [ok]"
  else
    note "demo C: dead node -> $NDYN/7 dynamic rows FAIL  [BROKEN]"; FAILURES=$((FAILURES+1))
  fi
fi

if [ "$FAILURES" -eq 0 ]; then
  note "prove-red: ALL demos flipped correctly — the suite fails correctly; exit 0"
  exit 0
else
  note "prove-red: $FAILURES demo(s) did NOT flip — suite cannot fail correctly; exit 1"
  exit 1
fi
