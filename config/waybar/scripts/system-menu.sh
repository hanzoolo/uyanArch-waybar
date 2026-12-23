#!/usr/bin/env bash
# SYSTEM control surface — rofi menu opened by left-clicking custom/system.
#
# Kept as a menu (not a GTK4 panel) for now: it mirrors the existing
# monitors/monitor-menu pattern and carries no new dependency. A richer
# GTK4 "system" panel is the natural phase-2 replacement.
#
# Entries are live-labelled with current state and dispatch to the same
# backends the SYSTEM hover reads.
set -euo pipefail

prof=$(powerprofilesctl get 2>/dev/null || echo '?')
b_cur=$(cat /sys/class/backlight/*/brightness 2>/dev/null | head -1)
b_max=$(cat /sys/class/backlight/*/max_brightness 2>/dev/null | head -1)
bright=$(( 100 * ${b_cur:-0} / ${b_max:-1} ))
upd=$(jq -r '.count // "?"' "${XDG_CACHE_HOME:-$HOME/.cache}/waybar-updates.json" 2>/dev/null || echo '?')

menu() {
  printf '%s\n' \
    "󰓾  Power profile — ${prof}" \
    "󰃠  Brightness — ${bright}%  (+)" \
    "󰃞  Brightness — ${bright}%  (−)" \
    "󰍹  Display settings…" \
    "󰚰  Updates — ${upd} pending"
}

choice=$(menu | rofi -dmenu -no-show-icons -p System -no-custom -theme-str 'window {width: 380px;}' || true)

case "$choice" in
  *"Power profile"*)      ~/.config/waybar/scripts/ppd-cycle.sh ;;
  *"Brightness"*"(+)"*)   swayosd-client --brightness +10 ;;
  *"Brightness"*"(−)"*)   swayosd-client --brightness -10 ;;
  *"Display settings"*)   ~/.config/hypr/scripts/monitors/monitor-menu ;;
  *"Updates"*)            ~/.config/waybar/scripts/updates-run.sh ;;
esac

pkill -RTMIN+12 waybar 2>/dev/null || true
