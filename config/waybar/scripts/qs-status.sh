#!/usr/bin/env bash
# QUICK SETTINGS button (custom/qs) — the Arch logo at the far right of the pill.
#
# Text   : the Arch glyph, always (a fixed width, so the pill never re-centres).
# Class  : "attention" when the system wants something (pending updates, a failed unit, the
#          root disk under 15 % free): style.css draws a small amber dot on the capsule.
#          "dnd" while Do not disturb is on (the sky-blue logo dims).
# Tooltip: a one-glance summary (updates · notifications · DND · keep awake / game mode).
# Click  : hypr/panels/launch qs (the card). Right-click: Settings.
#
# It also owns the update cache now that no bar module runs alerts.sh: when
# ~/.cache/waybar-updates.json is older than TTL it re-runs updates.sh in the
# background (checkupdates + paru -Qua take seconds), under a lock, then
# signals itself (RTMIN+13) so the new count shows.
set -uo pipefail
cd "$(dirname "$0")" && . ./_domain-lib.sh

CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/waybar-updates.json"
SEEN="$HOME/.local/state/quicksettings/seen.json"
TTL=1800
ARCH=$(printf '')            # nf-linux-archlinux

now=$(date +%s)
mtime=$(stat -c %Y "$CACHE" 2>/dev/null || echo 0)
if [ $(( now - mtime )) -gt "$TTL" ]; then
  # stdout/stderr MUST leave Waybar's pipe: Waybar reads this script until EOF, and a
  # background job still holding the pipe held the module's update for the whole check (7 s)
  ( flock -n 9 || exit 0
    ./updates.sh
    pkill -RTMIN+13 -x waybar ) 9>"${XDG_RUNTIME_DIR:-/tmp}/qs-updates.lock" \
      </dev/null >/dev/null 2>&1 &
  disown 2>/dev/null || true
fi

read -r upd upd_o upd_a < <(jq -r '"\(.count // 0) \(.official // 0) \(.aur // 0)"' "$CACHE" 2>/dev/null \
  || echo "0 0 0")
nfail=$(( $(systemctl --failed --no-legend --plain 2>/dev/null | grep -c .) \
        + $(systemctl --user --failed --no-legend --plain 2>/dev/null | grep -c .) ))
used=$(df --output=pcent / 2>/dev/null | tail -1 | tr -dc '0-9'); free=$(( 100 - ${used:-0} ))

# notifications not yet cleared in Quick Settings (same rule as qs_data._notifications)
cleared=$(jq -r '.cleared // 0' "$SEEN" 2>/dev/null || echo 0)
hidden=$(jq -c '.hidden // []' "$SEEN" 2>/dev/null || echo '[]')
notes=$( { makoctl list -j 2>/dev/null || echo '[]'; makoctl history -j 2>/dev/null || echo '[]'; } \
  | jq -s --argjson c "${cleared:-0}" --argjson h "${hidden:-[]}" '
      (.[0] | map(.id)) as $live | (add // []) as $all
      | ([$all[].id] | max // 0) as $newest
      | (if $newest < $c then 0 else $c end) as $c
      | [$all[] | select((.id as $i | $h | index($i)) | not)
                | select(.id > $c or (.id as $i | $live | index($i)))] | map(.id) | unique | length' \
  2>/dev/null || echo 0)

dnd=off; makoctl mode 2>/dev/null | grep -qx do-not-disturb && dnd=on
awake=$("$HOME/.config/hypr/scripts/keep-awake.sh" status 2>/dev/null)
game=$("$HOME/.config/hypr/scripts/game-mode.sh" status 2>/dev/null)

# both classes can apply at once (a JSON array): "dnd" dims the logo, "attention" adds the dot
classes=()
[ "$dnd" = on ] && classes+=(dnd)
{ [ "${upd:-0}" -gt 0 ] || [ "$nfail" -gt 0 ] || [ "$free" -lt 15 ]; } && classes+=(attention)

tt="$(hdr 'Quick Settings')${nl}${nl}"
tt+="$(row Updates "$([ "${upd:-0}" -gt 0 ] && echo "${upd}  (${upd_o} official · ${upd_a} AUR)" || echo 'none')")${nl}"
[ "$nfail" -gt 0 ] && tt+="$(row Failed "${nfail} unit$([ "$nfail" -gt 1 ] && echo s)")${nl}"
[ "$free" -lt 15 ] && tt+="$(row Disk "${free}% free on /")${nl}"
tt+="$(row Notifs "${notes}$([ "$dnd" = on ] && echo '  · Do not disturb')")${nl}"
[ "$awake" = on ] && tt+="$(row Awake 'on — no auto-lock')${nl}"
[ "$game" = on ] && tt+="$(row Game 'mode on')${nl}"
tt+="${nl}$(dim 'click: controls · notifications · search   right-click: Settings')"

jq -cn --arg t "$ARCH" --arg tt "$tt" '{text: $t, tooltip: $tt, class: $ARGS.positional}' \
  --args "${classes[@]}"
