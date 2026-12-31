#!/usr/bin/env bash
# EXTERNAL chaos/malice runner — separate invocation, never sourced by the
# deterministic suite (org:D-2128 / ADR-0005 rule 3). Disposable targets only.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ -z "${EHERMES_NODE_URL:-}" ]; then
  echo "EXTERNAL-CHAOS-MALICE: NOT-RUN (no disposable target node; pre-build or unset EHERMES_NODE_URL)"
  exit 0
fi

echo "EXTERNAL-CHAOS-MALICE: target $EHERMES_NODE_URL — chaos/malice probes are authored at certification time against the live build; this manifest (families + separation contract) is the pinned pre-build record."
echo "NOTE: chaos/malice results are a separate record, additive to the deterministic verdict; never estate production state."
exit 0
