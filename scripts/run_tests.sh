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
escript "$ROOT/test/contract_test.escript" "$ROOT" "$DIR"
rc=$?
rm -rf "$DIR"
exit "$rc"