#!/usr/bin/env bash
# Build-leg pipeline gate (ADR-0004 rule 1): fail the build on any
# interpreter-script artefact in the tree. The acceptance leg re-runs this
# gate independently (D-058, NB-3); it must stay side-effect free.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0

n=$(find "$ROOT" -name '*.py' -not -path '*/.git/*' | wc -l | tr -d ' ')
if [ "$n" != "0" ]; then
    echo "FAIL: $n source-file artefacts present (rule 1)"
    fail=1
fi

hits=$(grep -rnIE '(^|[;&|(=][[:space:]]*)python[0-9.]*([[:space:]]|$)' \
    --include='*.sh' --include='*.yml' --include='*.yaml' --include='Makefile*' \
    "$ROOT/scripts" "$ROOT/ci" "$ROOT/.github" "$ROOT/test" "$ROOT/qa" 2>/dev/null)
if [ -n "$hits" ]; then
    echo "FAIL: interpreter invocation in build/test/CI scripts: $hits"
    fail=1
fi

if [ "$fail" = "0" ]; then
    echo "ok: no interpreter-script artefacts in tree"
fi
exit "$fail"