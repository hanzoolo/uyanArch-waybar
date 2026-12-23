#!/usr/bin/env bash
# ALERTS — one contextual pill for "something needs your attention".
#
# Folds three unrelated-but-similar signals into a single module that is
# COMPLETELY HIDDEN (empty text) when everything is fine:
#
#   - pending updates        (official + AUR)      amber
#   - failed systemd units   (system + user)       red
#   - low free space on /    (<15% amber, <8% red)
#
# Why one pill and not three: each is silent almost all the time, and three
# permanently-empty modules cost three script runs and three CSS blocks for
# nothing. One pill keeps the bar's "contextual, hidden at zero" pattern.
#
# The update check (checkupdates + paru -Qua) is SLOW, so it is not run on
# every tick: scripts/updates.sh owns it and caches to
# ~/.cache/waybar-updates.json, and this script only re-runs it when that
# cache is older than TTL. Failed units and disk are cheap and checked every
# run, so a unit that fails shows up within one interval.
#
# Pure read layer, except for refreshing that cache.
set -uo pipefail
cd "$(dirname "$0")" && . ./_domain-lib.sh

CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/waybar-updates.json"
TTL=900        # 15 min

# --- updates (cached) ---------------------------------------------------
now=$(date +%s)
mtime=$(stat -c %Y "$CACHE" 2>/dev/null || echo 0)
if [ "${1:-}" = "refresh" ] || [ ! -s "$CACHE" ] || [ $(( now - mtime )) -gt "$TTL" ]; then
  ./updates.sh >/dev/null 2>&1 || true
fi
upd=0 upd_o=0 upd_a=0
if [ -s "$CACHE" ]; then
  read -r upd upd_o upd_a < <(
    jq -r '"\(.count // 0) \(.official // 0) \(.aur // 0)"' "$CACHE" 2>/dev/null
  ) || { upd=0; upd_o=0; upd_a=0; }
fi

# --- failed systemd units (system + user) -------------------------------
mapfile -t f_sys < <(systemctl --failed --no-legend --plain 2>/dev/null | awk 'NF{print $1}')
mapfile -t f_usr < <(systemctl --user --failed --no-legend --plain 2>/dev/null | awk 'NF{print $1}')
nfail=$(( ${#f_sys[@]} + ${#f_usr[@]} ))

# --- free space on / ----------------------------------------------------
read -r used_pct avail_h size_h < <(
  df -h --output=pcent,avail,size / 2>/dev/null | tail -1 | tr -d '%'
)
used_pct=${used_pct:-0}
free_pct=$(( 100 - used_pct ))

# --- assemble -----------------------------------------------------------
UPD=$(printf '\uf019')     # nf-fa-download
WARN=$(printf '\uf071')    # nf-fa-exclamation_triangle
DISK=$(printf '\uf0a0')    # nf-fa-hdd_o

parts=()
class=""

if (( nfail > 0 )); then
  parts+=("${WARN} ${nfail}")
  class="critical"
fi
if (( free_pct < 15 )); then
  parts+=("${DISK} ${free_pct}%")
  if (( free_pct < 8 )); then class="critical"
  elif [ -z "$class" ]; then class="warning"; fi
fi
if (( upd > 0 )); then
  parts+=("${UPD} ${upd}")
  [ -z "$class" ] && class="warning"
fi

# nothing wrong -> empty text -> the module hides itself
if (( ${#parts[@]} == 0 )); then
  emit "" "" ""
  exit 0
fi

text=""
for p in "${parts[@]}"; do
  [ -n "$text" ] && text+="  "
  text+="$p"
done

# --- tooltip (shared grammar) -------------------------------------------
tt="$(hdr Alerts)${nl}"

if (( nfail > 0 )); then
  tt+="${nl}$(sect 'Failed units')${nl}"
  for u in "${f_sys[@]}"; do tt+="$(row system "$u")${nl}"; done
  for u in "${f_usr[@]}"; do tt+="$(row user "$u")${nl}"; done
fi

if (( free_pct < 15 )); then
  tt+="${nl}$(sect Storage)${nl}"
  tt+="$(row / "${avail_h} free of ${size_h}  (${free_pct}%)")${nl}"
fi

if (( upd > 0 )); then
  tt+="${nl}$(sect Updates)${nl}"
  tt+="$(row official "$upd_o")${nl}"
  tt+="$(row AUR "$upd_a")${nl}"
  tt+="$(dim 'click to upgrade')${nl}"
fi

emit "$text" "${tt%"${nl}"}" "$class"
