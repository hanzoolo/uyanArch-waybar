#!/usr/bin/env bash
# Run a full system upgrade in a terminal, then refresh the Waybar module.
foot -e bash -c '"$HOME/.config/hypr/scripts/update/arch-update"; echo; read -n1 -rsp "Done — press any key to close."'
# re-check right away so Quick Settings' amber dot and update card clear after the upgrade
# (custom/qs, signal 13); RTMIN+8 is the old custom/alerts module
"$(dirname "$0")/updates.sh" >/dev/null 2>&1
pkill -RTMIN+13 -x waybar
pkill -RTMIN+8 waybar
