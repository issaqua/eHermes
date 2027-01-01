#!/bin/sh
# Coder-local contract test runner (build leg). Disposable node per run;
# results never land beside pinned qa/ bytes.
set -eu
export LD_LIBRARY_PATH=
. /opt/data/erlang/env.sh >/dev/null 2>&1
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PREFIX="${ERLANG_PREFIX:-/opt/data/erlang/otp/usr/lib/erlang}"
export ERL_LIBS="$PREFIX/lib"
DIR="$(mktemp -d "${TMPDIR:-/tmp}/ehermes-contract-XXXXXX")"
rc=0
escript "$ROOT/test/contract_test.escript" "$ROOT" "$DIR" || rc=1
rm -rf "$DIR"
# CHG-2026-1217-02 fold (ADR-0007 §7 M12): adapted infra-exempt guard
# battery — V1-V5 certified-fixture parity on the Erlang dispatch path.
DIR2="$(mktemp -d "${TMPDIR:-/tmp}/ehermes-guard-XXXXXX")"
escript "$ROOT/test/infra_exempt_guard.escript" "$ROOT" "$DIR2" || rc=1
rm -rf "$DIR2"
# CHG-2026-1216-01 Q1 fold (spec t_fa98aff8 §4 R9; kanban t_851fee46):
# receipt-timeout guard battery — wiring deferred to the implementation
# card per the suite header; red-from-birth cases must now be green.
DIR3="$(mktemp -d "${TMPDIR:-/tmp}/ehermes-receipt-guard-XXXXXX")"
escript "$ROOT/test/receipt_timeout_guard.escript" "$ROOT" "$DIR3" || rc=1
rm -rf "$DIR3"
exit "$rc"