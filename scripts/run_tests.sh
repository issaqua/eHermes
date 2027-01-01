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
exit "$rc"