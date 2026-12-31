#!/usr/bin/env bash
# Shared verdict formula for ACC-EHERMES-001. Sourced by run_suite.sh and
# prove_red.sh so the prove-red demonstration and the official run share ONE
# formula (no demo/production divergence).

# compute_verdict <results_tsv>
# results_tsv rows: check_id <TAB> family <TAB> status <TAB> detail
# status vocab: PASS | FAIL | EXPECTED-RED | SKIP
# Rule: any FAIL => verdict FAIL. EXPECTED-RED rows are labelled and never
# flip the verdict (ADR-0004 consequence: escalate rows are expected-red and
# must be said so, not silently failed). SKIP is treated as FAIL (no silent
# skips in an acceptance suite).
compute_verdict() {
  local f="$1"
  local fails skipped total
  fails=$(awk -F'\t' '$3 == "FAIL"' "$f" | wc -l | tr -d ' ')
  skipped=$(awk -F'\t' '$3 == "SKIP"' "$f" | wc -l | tr -d ' ')
  total=$(wc -l < "$f" | tr -d ' ')
  if [ "$total" -eq 0 ]; then
    echo "FAIL|0 rows — empty results is not a verdict"
    return 1
  fi
  if [ "$fails" -gt 0 ] || [ "$skipped" -gt 0 ]; then
    echo "FAIL|${fails} FAIL / ${skipped} SKIP of ${total} rows"
  else
    echo "PASS|0 FAIL / 0 SKIP of ${total} rows"
  fi
}

# gate0_verify <pins_file> <repo_root>
# Digest-pair detector: cite-time sha (pins.txt, recorded at authoring) vs
# run-time sha (bytes on disk now). Mismatch or missing file without a
# quality-lane edit row = FAIL ("suite bytes moved mid-build without a
# quality-lane edit"). Prints "ok" or "fail <reason>".
gate0_verify() {
  local pins="$1" root="$2"
  local line sha rel cur
  while IFS= read -r line; do
    case "$line" in
      \#* | '') continue ;;
    esac
    sha="${line%% *}"
    rel="${line#*  }"
    if [ ! -f "$root/$rel" ]; then
      echo "fail missing pinned file: $rel"
      return 1
    fi
    cur=$(sha256sum "$root/$rel" | awk '{print $1}')
    if [ "$cur" != "$sha" ]; then
      echo "fail digest mismatch: $rel (cite $sha vs run $cur)"
      return 1
    fi
  done < "$pins"
  echo "ok"
}
