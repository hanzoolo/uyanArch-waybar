#!/usr/bin/env bash
# DOUBLE-click the CLOCK (custom/phrase on-click) moves the bar between top and
# bottom. Until 2026-12-09 this ran from the empty bar space; with the pill
# that space is gone / inert, so the gesture lives on the clock.
#
# Waybar has no `on-double-click`, so the two presses are correlated here: the
# first click only records a timestamp, a second one within DOUBLE_MS acts. A
# single click is deliberately a no-op (the clock has no other left-click;
# scroll pages its calendar, right-click resets it).
set -euo pipefail

DOUBLE_MS=400
STATE="${XDG_RUNTIME_DIR:-/tmp}/waybar-bar-space.click"

now=$(date +%s%3N)
last=$(cat "$STATE" 2>/dev/null || echo 0)
[[ $last =~ ^[0-9]+$ ]] || last=0

if (( now - last <= DOUBLE_MS )); then
  rm -f "$STATE"
  exec "$(dirname "$(readlink -f "$0")")/bar-position.sh" toggle
fi

printf '%s' "$now" > "$STATE"
