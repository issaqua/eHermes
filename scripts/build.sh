#!/bin/sh
# Build leg: compile the OTP application and render the app file.
# No rebar3/relx on the pinned host (ADR-0001 pin); assembly is declarative
# (relx.config + sys.config at repo root) per TS-1.
set -eu
export LD_LIBRARY_PATH=
. /opt/data/erlang/env.sh >/dev/null 2>&1
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/ebin"
erlc -pa "$ROOT/ebin" -o "$ROOT/ebin" "$ROOT"/src/*.erl
mods=""
for f in "$ROOT"/src/*.erl; do
    m=$(basename "$f" .erl)
    if [ -z "$mods" ]; then mods="$m"; else mods="$mods, $m"; fi
done
cat > "$ROOT/ebin/ehermes.app" <<APPFILE
{application, ehermes, [
    {description, "eHermes OTP estate application"},
    {vsn, "0.1.0"},
    {modules, [$mods]},
    {registered, [ehr_root_sup, ehr_mnesia_sup, ehr_store_ids, ehr_store_txn,
                  ehr_mirror_sup, ehr_mirror_worker, ehr_divergence,
                  ehr_config_sup, ehr_config, ehr_model_sup, ehr_model,
                  ehr_session_sup, ehr_tool_sup, ehr_tool, ehr_gateway_sup,
                  ehr_gateway, ehr_cron_sup, ehr_cron, ehr_kanban_sup,
                  ehr_kanban, ehr_skills_sup, ehr_skills, ehr_health_sup,
                  ehr_health]},
    {mod, {ehermes_app, []}},
    {applications, [kernel, stdlib]}
]}.
APPFILE
echo "build ok: $(ls "$ROOT"/ebin/*.beam | wc -l | tr -d ' ') beams"