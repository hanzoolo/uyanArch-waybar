#!/usr/bin/env bash
# Extra content shown INSIDE the AI capsule while it is hovered
# (revealed child of group/ai). Same data source as ai-usage.sh — the
# cache written by ai-usage-collect.sh. Read-only, plain text.
#
# The leader pill already shows the usage %, so this adds the service name
# and the remaining session; together the hovered capsule reads e.g.
#   󰚩 38%   CLAUDE PRO  ·  session 2h 3m left
set -uo pipefail

F="${XDG_STATE_HOME:-$HOME/.local/state}/ai-usage/claude.json"
[ -f "$F" ] || { printf '\n'; exit 0; }
jq -e . "$F" >/dev/null 2>&1 || { printf '\n'; exit 0; }

IFS=$'\t' read -r plan reset < <(
  jq -r '[(.plan // "?"),
          (.windows.session.resets_at // "-")] | @tsv' "$F")

svc="CLAUDE $(printf '%s' "$plan" | tr '[:lower:]' '[:upper:]')"

cd="?"
if [ "$reset" != "-" ]; then
  now=$(date +%s)
  t=$(date -d "$reset" +%s 2>/dev/null || echo "$now")
  s=$(( t - now )); (( s < 0 )) && s=0
  h=$(( s / 3600 )); m=$(( (s % 3600) / 60 ))
  cd="${h}h ${m}m left"
fi

printf '%s  ·  session %s\n' "$svc" "$cd"
