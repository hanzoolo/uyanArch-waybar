#!/usr/bin/env bash
# Waybar auto-hide — read / set the mode, and make config.jsonc match it.
#
#   bar-autohide.sh get          prints  on | off
#   bar-autohide.sh on | off     set the mode (state file) and sync
#   bar-autohide.sh sync         make config.jsonc match the state file
#
# The mode lives in ~/.local/state/waybar-autohide/state.json ("enabled"), shared
# with scripts/autohide.sh (the daemon that actually shows / hides the bar) and
# the Settings panel. Auto-hide needs two Waybar keys that are only read at
# startup — `exclusive` (reserve screen space) and `start_hidden` — so sync
# rewrites them in config.jsonc and RESTARTS Waybar, exactly like
# bar-position.sh (never SIGUSR2: an in-place reload segfaults Waybar).
set -euo pipefail

CFG="${WAYBAR_CONFIG:-$HOME/.config/waybar/config.jsonc}"
STATE="${AUTOHIDE_STATE:-$HOME/.local/state/waybar-autohide/state.json}"

enabled() { jq -r '.enabled // false' "$STATE" 2>/dev/null || echo false; }

cfg_hidden() {   # what config.jsonc currently says
  sed -n 's/.*"start_hidden"[[:space:]]*:[[:space:]]*\(true\|false\).*/\1/p' "$CFG" | head -n1
}

set_state() {
  mkdir -p "$(dirname "$STATE")"
  [ -s "$STATE" ] || echo '{}' > "$STATE"
  local tmp; tmp=$(mktemp "$STATE.XXXXXX")
  jq --argjson v "$1" '.enabled = $v' "$STATE" > "$tmp" && mv "$tmp" "$STATE"
}

sync() {
  local want=false; [ "$(enabled)" = true ] && want=true
  [ "$(cfg_hidden)" = "$want" ] && return 0
  local excl=true; [ "$want" = true ] && excl=false
  local tmp; tmp=$(mktemp "${CFG}.XXXXXX")
  sed -e 's/\("exclusive"[[:space:]]*:[[:space:]]*\)\(true\|false\)/\1'"$excl"'/' \
      -e 's/\("start_hidden"[[:space:]]*:[[:space:]]*\)\(true\|false\)/\1'"$want"'/' \
      "$CFG" > "$tmp"
  if [ -s "$tmp" ] && grep -q "\"start_hidden\": $want" "$tmp" \
                   && grep -q "\"exclusive\": $excl" "$tmp"; then
    chmod --reference="$CFG" "$tmp"
    mv "$tmp" "$CFG"
    # Detached: this script may itself be a child of the Waybar being killed.
    setsid --fork sh -c 'killall waybar 2>/dev/null; sleep 0.4;
                         hyprctl dispatch exec waybar' >/dev/null 2>&1 || true
  else
    rm -f "$tmp"
    echo "bar-autohide.sh: refusing to write a bad config" >&2
    exit 1
  fi
}

case "${1:-get}" in
  get)  [ "$(enabled)" = true ] && echo on || echo off ;;
  on)   set_state true;  sync ;;
  off)  set_state false; sync ;;
  sync) sync ;;
  *)    echo "usage: bar-autohide.sh [get|on|off|sync]" >&2; exit 2 ;;
esac
