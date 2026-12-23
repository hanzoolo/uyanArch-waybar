#!/usr/bin/env bash
# SYSTEM domain pill (custom/system).
#
# User intent: "glance at machine health" (hover) / "change a machine setting"
# (left-click -> system-menu). Icon-only; colours amber/red on thermal stress.
# Brightness is on scroll (also on the XF86 keys).
#
# Pure read layer. Reads a cached updates count (updates.sh owns the slow
# checkupdates/paru call on its own hourly interval).
set -uo pipefail
cd "$(dirname "$0")" && . ./_domain-lib.sh

cache="${XDG_CACHE_HOME:-$HOME/.cache}/waybar-sys-cpu"
upd_cache="${XDG_CACHE_HOME:-$HOME/.cache}/waybar-updates.json"

# --- CPU % (delta vs previous sample) --------------------------------------
read -r _ u n s idle iow irq sirq steal _ < /proc/stat
total=$((u + n + s + idle + iow + irq + sirq + steal)); busy=$((total - idle - iow))
cpu=0
if [ -r "$cache" ]; then
  read -r pt pb < "$cache" || true
  dt=$((total - ${pt:-0})); db=$((busy - ${pb:-0}))
  [ "$dt" -gt 0 ] && cpu=$((100 * db / dt))
fi
printf '%s %s\n' "$total" "$busy" > "$cache"
[ "$cpu" -lt 0 ] && cpu=0; [ "$cpu" -gt 100 ] && cpu=100

ram=$(free -b | awk '/^Mem:/{printf "%d", $3 / $2 * 100}')

t_raw=$(cat /sys/devices/platform/coretemp.0/hwmon/hwmon*/temp1_input 2>/dev/null | head -1)
temp=$(( ${t_raw:-0} / 1000 ))

fan=$(cat "$HOME/.cache/fanmode" 2>/dev/null || echo '?')
prof=$(powerprofilesctl get 2>/dev/null || echo '?')

b_cur=$(cat /sys/class/backlight/*/brightness 2>/dev/null | head -1)
b_max=$(cat /sys/class/backlight/*/max_brightness 2>/dev/null | head -1)
bright=$(( 100 * ${b_cur:-0} / ${b_max:-1} ))

disp=$(~/.config/hypr/scripts/monitors/monitor-status 2>/dev/null \
        | awk -F' : ' '/^Profile/{print $2; exit}' | sed 's/  */ /g')
disp=${disp:-unknown}

upd=$(jq -r '.count // "?"' "$upd_cache" 2>/dev/null || echo '?')

# --- Level 1 -------------------------------------------------------------
icon=$(printf '')          # nf-fa-microchip
class="normal"
if   [ "$temp" -ge 85 ]; then class="critical"
elif [ "$temp" -ge 75 ]; then class="warning"
fi

# --- Level 2 (single column — always aligned) -------------------------
case "$upd" in
  0)   upd_txt="up to date" ;;
  '?') upd_txt="—" ;;
  *)   upd_txt="$upd pending" ;;
esac

tt="$(hdr System)${nl}${nl}"
tt+="$(sect Health)${nl}"
tt+="$(row CPU  "${cpu}%")${nl}"
tt+="$(row RAM  "${ram}%")${nl}"
tt+="$(row Temp "${temp}°C")${nl}"
tt+="$(row Fan  "$fan")${nl}${nl}"
tt+="$(sect Config)${nl}"
tt+="$(row Power   "$prof")${nl}"
tt+="$(row Bright  "${bright}%")${nl}"
tt+="$(row Display "$disp")${nl}"
tt+="$(row Updates "$upd_txt")"

emit "$icon" "$tt" "$class"
