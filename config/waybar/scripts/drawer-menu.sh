#!/usr/bin/env bash
# Control-centre "drawer" actions — opened by clicking the drawer glyph.
#
# Hovering the drawer slides the system tray out (native group drawer) and
# shows the status summary (drawer-status.sh). This menu is the *actions*:
# everything the secondary bar icons used to offer.
set -euo pipefail

if makoctl mode 2>/dev/null | grep -q do-not-disturb; then dnd="on"; else dnd="off"; fi
upd=$(jq -r '.count // "?"' "${XDG_CACHE_HOME:-$HOME/.cache}/waybar-updates.json" 2>/dev/null || echo '?')

entries=(
  "󰂚  Notifications — Do Not Disturb: ${dnd}"
  "󰃨  Notifications — restore last dismissed"
  "󰎟  Notifications — clear all on screen"
  "󰍹  Display / screen configuration"
  "󰚰  Updates — check & upgrade  (${upd})"
  "󰕾  Audio — mixer & devices"
  "󰤨  Network — connections"
  "󰋝  EasyEffects — window"
  "󰅇  Clipboard — history  (SUPER+V)"
  "󰃬  Calculator — Qalculate!"
  "󰌌  Keybinds — Hyprland cheatsheet"
  "󰒓  Settings — lock, display, notifications"
  "󰀻  Apps & storage — installed, running, cleanup"
  "󰸉  Looks — themes & wallpaper sets"
  "󰐥  Power / session…"
)

choice=$(printf '%s\n' "${entries[@]}" \
  | rofi -dmenu -no-show-icons -p "Control centre" -no-custom \
         -theme-str 'window {width: 480px; location: north east; anchor: north east; x-offset: -8px; y-offset: 8px;}' || true)

case "$choice" in
  *"Do Not Disturb"*)    ~/.config/waybar/scripts/dnd.sh toggle ;;
  *"restore last"*)      makoctl restore ;;
  *"clear all"*)         makoctl dismiss --all ;;
  *"Display / screen"*)  ~/.config/hypr/scripts/monitors/monitor-menu ;;
  *"Updates"*)           ~/.config/waybar/scripts/updates-run.sh ;;
  *"Audio"*)             pavucontrol ;;
  *"Network"*)           nm-connection-editor ;;
  *"EasyEffects"*)       easyeffects ;;
  *"Clipboard"*)         cliphist list | rofi -dmenu -no-show-icons -p Clipboard -no-custom -display-columns 2 | cliphist decode | wl-copy ;;
  *"Calculator"*)        qalculate-gtk ;;
  *"Keybinds"*)          ~/.config/hypr/panels/launch keys ;;
  *"Settings"*)          ~/.config/controlpanel/controlpanel ;;
  *"Apps & storage"*)    ~/.config/controlpanel/controlpanel --page "Apps & Storage" ;;
  *"Looks"*)             ~/.config/controlpanel/looks ;;
  *"Power / session"*)   wlogout ;;
esac

pkill -RTMIN+7 waybar 2>/dev/null || true
