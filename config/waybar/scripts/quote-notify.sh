#!/usr/bin/env bash
# Quote notifications — every N minutes, one random quote as a low-urgency
# notification (app name "Quotes", so Settings > Notifications per-app rules
# — sound, mute — apply to it). The bar is usually hidden, so this is where
# quotes are actually seen. Settings > Quotes turns it on/off and sets N.
#
#   quote-notify.sh        the daemon (exec-once in hypr/hyprland.conf)
#   quote-notify.sh now    send one now (Settings > Quotes "Send one now")
#
# Settings are re-read every minute (quote.sh), so changes need no restart.
# The first quote comes N minutes after login, not at login; the last send
# time lives in $XDG_RUNTIME_DIR so a daemon restart doesn't send again.
# Skipped while the screen is locked (the lock screen shows its own quote);
# mako's do-not-disturb hides it as it does every notification.
set -uo pipefail

HERE="$(dirname "$(readlink -f "$0")")"
RUN="${XDG_RUNTIME_DIR:-/tmp}"
LAST="${QN_LAST:-$RUN/quote-notify.last}"
LOCK="${QN_LOCK:-$RUN/quote-notify.lock}"
TICK="${QN_TICK:-60}"        # seconds between checks (tests shorten it)
UNIT="${QN_UNIT:-60}"        # seconds per "minute" of notify_min (tests shorten it)

send() {
  local q; q=$("$HERE/quote.sh" pick)
  [ -n "$q" ] || return 0
  notify-send -a Quotes -u low -i format-text-blockquote "$q" 2>/dev/null
  printf -v now '%(%s)T' -1; echo "$now" > "$LAST"
}

if [ "${1:-}" = now ]; then send; exit 0; fi

exec 9>"$LOCK"; flock -n 9 || exit 0     # single instance

printf -v now '%(%s)T' -1
[ -s "$LAST" ] || echo "$now" > "$LAST"   # first quote N minutes from now

while :; do
  sleep "$TICK"
  "$HERE/quote.sh" enabled notify || continue
  min=$("$HERE/quote.sh" get notify_min)
  [[ $min =~ ^[0-9]+$ ]] && (( min >= 1 )) || min=60
  read -r last < "$LAST" 2>/dev/null; [[ ${last:-} =~ ^[0-9]+$ ]] || last=0
  printf -v now '%(%s)T' -1
  (( now - last >= min * UNIT )) || continue
  pgrep -x hyprlock >/dev/null && continue
  send
done
