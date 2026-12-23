#!/usr/bin/env bash
# Pending updates. Feeds two consumers:
#   - custom/updates  : contextual pill, hidden (empty text) when count is 0
#   - custom/system   : reads .count for the SYSTEM hover
# JSON: {text, tooltip, class, count, official, aur}
pac=$(checkupdates 2>/dev/null | wc -l)
aur=$(paru -Qua 2>/dev/null | wc -l)
tot=$((pac + aur))

if (( tot == 0 )); then
  text=""
else
  text="$(printf '\uf019') ${tot}"
fi

out=$(jq -cn --arg t "$text" \
      --argjson c "$tot" --argjson p "$pac" --argjson a "$aur" \
      '{text:$t,
        tooltip:(if $c==0 then "System up to date"
                 else "\($p) official + \($a) AUR updates pending" end),
        class:(if $c>=100 then "many" else "some" end),
        count:$c, official:$p, aur:$a}')

# Cache for the SYSTEM hover (sys-domain.sh reads .count from here so it
# never has to run checkupdates itself).
printf '%s\n' "$out" > "${XDG_CACHE_HOME:-$HOME/.cache}/waybar-updates.json"
printf '%s\n' "$out"
