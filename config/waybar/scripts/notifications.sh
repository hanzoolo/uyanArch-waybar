#!/usr/bin/env bash
# NOTIFICATIONS domain pill (custom/notifications).
#
# User intent: "silence / un-silence notifications" (left-click) and "what did
# I miss" (hover + middle-click to restore). DND lives here, not under SYSTEM
# — it is a notification concern.
#
#   left   -> toggle Do Not Disturb        (dnd.sh -> makoctl mode)
#   middle -> restore last dismissed        (makoctl restore)
#   right  -> dismiss all visible           (makoctl dismiss --all)
#
# Pure read layer for the display; the click actions are in config.jsonc.
set -uo pipefail
cd "$(dirname "$0")" && . ./_domain-lib.sh

BELL=$(printf '\uf0f3')        # nf-fa-bell
BELL_OFF=$(printf '\uf1f6')    # nf-fa-bell-slash

mode=$(makoctl mode 2>/dev/null)
if printf '%s\n' "$mode" | grep -q 'do-not-disturb'; then
  dnd=1; icon="$BELL_OFF"; class="dnd"; state="on"
else
  dnd=0; icon="$BELL";     class="normal"; state="off"
fi

hist=$(makoctl history 2>/dev/null | grep -c '^Notification' || true)
shown=$(makoctl list 2>/dev/null | grep -c '^Notification' || true)

tt="$(hdr Notifications)${nl}${nl}"
tt+="$(row 'Do Not Disturb' "$state")${nl}"
tt+="$(row 'On screen' "$shown")${nl}"
tt+="$(row 'In history' "$hist")"
[ "$dnd" = 1 ] && tt+="${nl}${nl}$(dim 'middle-click: restore last  ·  right-click: clear')"

emit "$icon" "$tt" "$class"
