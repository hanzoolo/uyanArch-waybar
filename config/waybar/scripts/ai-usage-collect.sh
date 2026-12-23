#!/usr/bin/env bash
# ai-usage-collect.sh
#
# Collector for the Waybar AI usage indicator.
# Gathers Claude Code usage into a normalized JSON cache; the Waybar module
# (ai-usage.sh) is a pure display layer that only reads that cache.
#
# This script does ALL network + auth + parsing:
#   - provider limits: GET https://api.anthropic.com/api/oauth/usage
#       (undocumented first-party endpoint that backs the `/usage` command)
#       auth: Bearer token from ~/.claude/.credentials.json (read-only),
#       header: anthropic-beta: oauth-2025-04-20
#   - local token stats: parsed from ~/.claude/projects/**/*.jsonl
#
# Output: ${XDG_STATE_HOME:-~/.local/state}/ai-usage/claude.json  (mode 0600)
#
# Run by the ai-usage-collect.timer user unit every 5 min; also on Waybar click.
# Token renewal: the access token lasts ~8 h and only Claude Code refreshes it, so
# with only claude.ai web in use it would expire and the pill would go grey. When it
# is (nearly) expired, or the endpoint says 401, renew_token runs `claude auth status`
# so Claude Code renews and saves it itself. Never use the refresh token here: it
# rotates on use, and a second user of it logs Claude Code out.
# Never writes credentials anywhere. On any failure it keeps the last good
# window/usage data and marks the cache ok:false so the bar degrades gracefully.

set -uo pipefail

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/ai-usage"
CRED="$HOME/.claude/.credentials.json"
PROJECTS="$HOME/.claude/projects"
OUT="$STATE_DIR/claude.json"
LOCK="$STATE_DIR/.collect.lock"
ENDPOINT="https://api.anthropic.com/api/oauth/usage"
BETA="oauth-2025-04-20"

mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR" 2>/dev/null || true

# Single-flight: many Waybar windows / a click + the timer must not race.
exec 9>"$LOCK" || exit 0
flock -n 9 || exit 0

command -v jq >/dev/null   || { echo "ai-usage-collect: jq not found" >&2; exit 1; }
command -v curl >/dev/null || { echo "ai-usage-collect: curl not found" >&2; exit 1; }

now_iso() { date -u +%Y-%m-%dT%H:%M:%S+00:00; }

prev='{}'
[ -f "$OUT" ] && prev="$(cat "$OUT" 2>/dev/null || echo '{}')"
# guard against a corrupt cache
echo "$prev" | jq -e . >/dev/null 2>&1 || prev='{}'

write_out() { # stdin = json
  local tmp="$OUT.tmp.$$"
  cat > "$tmp" && mv "$tmp" "$OUT" && chmod 600 "$OUT" 2>/dev/null || true
}

emit_error() { # $1 = reason
  jq -n --argjson prev "$prev" --arg ts "$(now_iso)" --arg err "$1" '
    ($prev // {}) as $p | {
      schema: 1, provider: "claude", display_name: "Claude Code",
      updated_at: $ts, ok: false, error: $err,
      plan: ($p.plan // null),
      windows: ($p.windows // {}),
      local_usage: ($p.local_usage // {available:false})
    }' | write_out
}

# --- auth -------------------------------------------------------------------
[ -r "$CRED" ] || { emit_error "not authenticated (no credentials file)"; exit 0; }
read_cred() {
  TOKEN="$(jq -r '.claudeAiOauth.accessToken // empty' "$CRED" 2>/dev/null)"
  PLAN="$(jq -r '.claudeAiOauth.subscriptionType // "unknown"' "$CRED" 2>/dev/null)"
  EXPIRES_MS="$(jq -r '.claudeAiOauth.expiresAt // 0' "$CRED" 2>/dev/null)"
  [[ "$EXPIRES_MS" =~ ^[0-9]+$ ]] || EXPIRES_MS=0
}

# Ask Claude Code to renew its own token (once per run). Absolute path: the
# systemd user PATH has no ~/.local/bin.
CLAUDE_BIN="$HOME/.local/bin/claude"
RENEWED=0
renew_token() {
  (( RENEWED )) && return 1
  RENEWED=1
  [ -x "$CLAUDE_BIN" ] || return 1
  timeout 15 "$CLAUDE_BIN" auth status </dev/null >/dev/null 2>&1
  read_cred
}

read_cred
[ -n "$TOKEN" ] || { emit_error "not authenticated (no token)"; exit 0; }
# expired or under 5 min left: renew before asking
(( EXPIRES_MS / 1000 < $(date +%s) + 300 )) && renew_token

# --- provider limits ------------------------------------------------------
# --retry-max-time: a 429 carries Retry-After, which curl obeys past --max-time;
# unbounded, that outlived TimeoutStartSec and the run died without a word.
fetch() {
  resp="$(curl -sS --connect-timeout 5 --max-time 8 --retry 1 --retry-delay 2 --retry-max-time 10 \
    -H "Authorization: Bearer $TOKEN" \
    -H "anthropic-beta: $BETA" \
    -w $'\n%{http_code}' "$ENDPOINT" 2>/dev/null)"
  code="${resp##*$'\n'}"
  body="${resp%$'\n'*}"
}
fetch
# rejected although the clock said valid: renew once and retry
if [[ "$code" == 401 || "$code" == 403 ]] && renew_token; then
  fetch
fi

case "$code" in
  200) : ;;
  401|403) emit_error "auth rejected (token expired; open Claude Code once to sign in again)"; exit 0 ;;
  # rate-limited: keep the last good cache untouched (the ring keeps its colour and
  # turns "stale" after 15 min) instead of greying it; say so in the journal
  429)     echo "ai-usage-collect: usage endpoint rate-limited (HTTP 429); cache kept" >&2; exit 0 ;;
  *)       emit_error "usage endpoint HTTP ${code:-000}"; exit 0 ;;
esac
echo "$body" | jq -e 'has("five_hour")' >/dev/null 2>&1 \
  || { emit_error "usage endpoint returned unexpected JSON"; exit 0; }

# --- local token stats (best-effort; never fatal) ------------------------
local_usage="$(python3 - "$PROJECTS" "$OUT" <<'PY' 2>/dev/null || echo '{"available":false}'
import sys, os, json, glob, time
from datetime import datetime, timedelta, timezone

root = sys.argv[1]
now = datetime.now(timezone.utc)
midnight_local = datetime.now().astimezone().replace(hour=0, minute=0, second=0, microsecond=0)
week_ago = now.timestamp() - 7 * 86400
first_day = (midnight_local - timedelta(days=83)).date()  # daily: today + the 83 before it (12 weeks)

# "new" tokens = prompt + completion + cache writes. Cache *reads* (re-feeding
# an already-cached context each turn) are counted separately: they dominate
# raw totals by 50-100x and would make the number meaningless as "usage".
TOK_KEYS = ("input_tokens", "output_tokens", "cache_creation_input_tokens")

today = 0
week = 0
today_cache_read = 0
week_cache_read = 0
by_model = {}
daily = {}
seen = False

for path in glob.glob(os.path.join(root, "*", "*.jsonl")):
    try:
        if os.path.getmtime(path) < week_ago - 86400:
            continue
    except OSError:
        continue
    try:
        f = open(path, "r", encoding="utf-8", errors="replace")
    except OSError:
        continue
    with f:
        for line in f:
            if '"assistant"' not in line:
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if d.get("type") != "assistant":
                continue
            msg = d.get("message") or {}
            u = msg.get("usage") or {}
            n = sum(int(u.get(k, 0) or 0) for k in TOK_KEYS)
            cr = int(u.get("cache_read_input_tokens", 0) or 0)
            if not n and not cr:
                continue
            ts = d.get("timestamp")
            try:
                t = datetime.fromisoformat(ts.replace("Z", "+00:00"))
            except (ValueError, AttributeError):
                continue
            seen = True
            if n and t.astimezone().date() >= first_day:
                day = t.astimezone().date().isoformat()
                daily[day] = daily.get(day, 0) + n
            if t.timestamp() >= week_ago:
                week += n
                week_cache_read += cr
            if t.astimezone() >= midnight_local:
                today += n
                today_cache_read += cr
                model = msg.get("model") or "unknown"
                by_model[model] = by_model.get(model, 0) + n

# The dashboard's 7-day chart and 12-week calendar. The cache keeps its own copy, so a day stays charted
# after Claude Code prunes that day's log: the larger total of the two wins.
try:
    with open(sys.argv[2], encoding="utf-8") as f:
        kept = json.load(f)["local_usage"]["daily"]
    for day, n in kept.items():
        if day >= first_day.isoformat():
            daily[day] = max(int(n), daily.get(day, 0))
except (OSError, ValueError, KeyError, TypeError):
    pass

print(json.dumps({
    "available": bool(seen),
    "today_tokens": today,
    "week_tokens": week,
    "today_cache_read_tokens": today_cache_read,
    "week_cache_read_tokens": week_cache_read,
    "by_model": by_model,
    "daily": dict(sorted(daily.items())),
    "note": "local activity totals (new tokens; cache reads counted separately), not plan-metered",
}))
PY
)"
echo "$local_usage" | jq -e . >/dev/null 2>&1 || local_usage='{"available":false}'

# --- normalize + write --------------------------------------------------
jq -n \
  --argjson u "$body" \
  --argjson local "$local_usage" \
  --arg ts "$(now_iso)" \
  --arg plan "$PLAN" '
  ($u.limits // []) as $lim |
  def sev($g): (first($lim[] | select(.group == $g) | .severity) // "normal");
  def win($o; $g):
    if $o == null then {available: false}
    else {
      available: true,
      percent: ($o.utilization // null),
      resets_at: ($o.resets_at // null),
      severity: sev($g)
    } end;
  {
    schema: 1,
    provider: "claude",
    display_name: "Claude Code",
    updated_at: $ts,
    ok: true,
    error: null,
    plan: $plan,
    windows: {
      session:       win($u.five_hour;        "session"),
      weekly:        win($u.seven_day;        "weekly"),
      weekly_opus:   win($u.seven_day_opus;   "weekly"),
      weekly_sonnet: win($u.seven_day_sonnet; "weekly")
    },
    local_usage: $local
  }' | write_out
