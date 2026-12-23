#!/usr/bin/env bash
# DRAWER — the always-visible child of group/drawer.
#
# Text  : the control-centre glyph (amber if something wants attention).
# Hover : a single summary of every secondary status that used to be its own
#         bar icon — screen + refresh rate, notifications, updates, and the
#         live app indicators (EasyEffects, Network).
# Click : drawer-menu.sh (rofi actions).
# Hovering the group also slides the system tray out (native drawer).
#
# Pure read layer.
set -uo pipefail
cd "$(dirname "$0")" && . ./_domain-lib.sh

ICON=$(printf '\U000f062e')      # nf-md-tune — sliders / control centre

# --- screens + refresh rate ------------------------------------------
screens=$(hyprctl monitors -j 2>/dev/null | jq -r '
  sort_by(.focused|not)[]
  | "\(.name)  \(.refreshRate|round) Hz"' 2>/dev/null)
[ -z "$screens" ] && screens="unknown"

# --- updates -------------------------------------------------------
upd=$(jq -r '.count // "?"' "${XDG_CACHE_HOME:-$HOME/.cache}/waybar-updates.json" 2>/dev/null || echo '?')

# --- notifications ----------------------------------------------
shown=$(makoctl list 2>/dev/null | grep -c '^Notification' || true)
hist=$(makoctl history 2>/dev/null | grep -c '^Notification' || true)
dnd="off"; makoctl mode 2>/dev/null | grep -q do-not-disturb && dnd="on"

# --- live app indicators ------------------------------------
ee="off"; pgrep -x easyeffects >/dev/null 2>&1 && ee="running"

net=$(nmcli -t -f TYPE,STATE,CONNECTION dev status 2>/dev/null \
      | awk -F: '$2=="connected" && $1!="loopback" && $1!="bridge"{print $3}' \
      | sed ':a;N;$!ba;s/\n/  ·  /g')
[ -z "$net" ] && net="offline"

# --- attention? ------------------------------------------
class="normal"
{ [ "$upd" != 0 ] && [ "$upd" != '?' ]; } && class="attention"
[ "$dnd" = on ] && class="attention"

# --- tooltip -----------------------------------------
nl=$'\n'
tt="$(hdr 'Control centre')${nl}${nl}"
first=1
while IFS= read -r line; do
  [ -z "$line" ] && continue
  if [ $first = 1 ]; then tt+="$(row Screen "$line")${nl}"; first=0
  else tt+="$(row '' "$line")${nl}"; fi
done <<< "$screens"
tt+="${nl}"
tt+="$(row Updates "$([ "$upd" = 0 ] && echo 'none' || echo "$upd available")")${nl}"
tt+="$(row Notifs "${shown} on screen · ${hist} in history$([ "$dnd" = on ] && echo '  · DND')")${nl}"
tt+="$(row 'EasyEffects' "$ee")${nl}"
tt+="$(row Network "$net")${nl}${nl}"
tt+="$(dim 'click: notifications · display · updates · audio · effects · network')"

emit "$ICON" "$tt" "$class"
