#!/usr/bin/env bash
# Waybar bar edge — read / set / toggle the bar's `position`.
#
# Waybar exposes no runtime IPC for the bar edge, so config.jsonc IS the state:
# rewrite the single `"position"` key and reload the ONE running instance in
# place (SIGUSR2 — PID unchanged; never start a second waybar against the same
# outputs). Everything that needs to know where the bar sits reads the same key
# back (`bar-position.sh get`): scripts/phrase.sh, hypr/panels/_panel.py.
set -euo pipefail

CFG="${WAYBAR_CONFIG:-$HOME/.config/waybar/config.jsonc}"

current() {
  sed -n 's/.*"position"[[:space:]]*:[[:space:]]*"\([a-z]*\)".*/\1/p' "$CFG" | head -n1
}

case "${1:-toggle}" in
  get)        current; exit 0 ;;
  top|bottom) new=$1 ;;
  toggle)     if [ "$(current)" = "bottom" ]; then new=top; else new=bottom; fi ;;
  *)          echo "usage: bar-position.sh [get|toggle|top|bottom]" >&2; exit 2 ;;
esac

[ "$(current)" = "$new" ] && exit 0

# Rewrite via a temp file so a failed write can never leave a truncated config.
tmp=$(mktemp "${CFG}.XXXXXX")
sed '0,/"position"[[:space:]]*:[[:space:]]*"[a-z]*"/s//"position": "'"$new"'"/' "$CFG" > "$tmp"
if [ -s "$tmp" ] && grep -q "\"position\": \"$new\"" "$tmp"; then
  chmod --reference="$CFG" "$tmp"
  mv "$tmp" "$CFG"
  # the bar's two layer margins differ (screen edge vs window side, Settings > Waybar > Gap to
  # windows, 2026-12-10): regenerate look.jsonc for the new edge BEFORE the restart reads it
  [ -n "${WAYBAR_CONFIG:-}" ] || "$(dirname "$(readlink -f "$0")")/bar-look.py" apply --no-restart \
    >/dev/null 2>&1 || true
  # Full RESTART, not SIGUSR2. Two reasons: the bar edge is a layer-shell
  # anchor set when the surface is created, and an in-place reload here
  # reliably segfaults Waybar while a media player is alive (the mpris module's
  # Glib::Dispatcher is destroyed by the reload while libplayerctl still holds
  # a callback to it -- same backtrace as the 2026-08-29 / 08-31 crashes).
  # Detached, because this script is itself a child of the Waybar being killed.
  setsid --fork sh -c 'killall waybar 2>/dev/null; sleep 0.4;
                       hyprctl dispatch exec waybar' >/dev/null 2>&1 || true
else
  rm -f "$tmp"
  echo "bar-position.sh: refusing to write a bad config" >&2
  exit 1
fi
