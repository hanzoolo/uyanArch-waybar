#!/usr/bin/env bash
# Waybar custom/dnd — Do Not Disturb indicator + toggle.
# UI chain:  Waybar  ->  this script  ->  makoctl  ->  mako
#
#   (no arg)  print Waybar JSON for the current mako mode
#   toggle    flip the do-not-disturb mode, then refresh the module (RTMIN+11)

set -euo pipefail

if [ "${1:-}" = "toggle" ]; then
    makoctl mode -t do-not-disturb >/dev/null
    pkill -RTMIN+11 waybar || true
    exit 0
fi

if makoctl mode | grep -qx 'do-not-disturb'; then
    printf '{"text":"󰂛","alt":"on","class":"dnd-on","tooltip":"Do Not Disturb: ON\\nLeft-click to resume notifications"}\n'
else
    printf '{"text":"󰂚","alt":"off","class":"dnd-off","tooltip":"Notifications: ON\\nLeft-click for Do Not Disturb"}\n'
fi
