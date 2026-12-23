#!/usr/bin/env bash
# ring.sh <ram|fan|temp|ai|vol|pomo|bright|wifi|bt> — ring indicators for Waybar `image` modules
# (2026-12-09, floating-islands redesign).
#
# Waybar is GTK3 and has no circular progress widget, so a ring is a small SVG
# picture: a dim track circle, an arc whose length is the value
# (stroke-dasharray), and the domain's Nerd Font glyph in the middle. This
# script works the value out, writes the SVG atomically into
# $XDG_RUNTIME_DIR/waybar-rings/, and prints what the image module wants:
#
#   <path>\n<tooltip>
#
# To hide a ring (`pomo` while no Pomodoro is active) print a path that does
# not exist (hide_ring): the module hides its image and gets the `.empty`
# class. Printing NOTHING does not hide it -- Waybar's image module keeps its
# previous path on empty output, so the last ring stayed on the bar after
# every Pomodoro (found 2026-12-10: a paused ring stuck from login on).
# The number itself is NOT in the ring: it sits beside it, in the module that already showed it.
#
# Pure read layer: reads /proc, sysfs, wpctl, the ai-usage cache and the
# Pomodoro block of tasks.json. Never writes anything but its own SVGs.
# Colours come from _domain-lib.sh, which the theme engine recolours.
#
# Testing: RING_FORCE=<0-100> overrides the value (to see the amber/red arcs),
# RING_DIR=<dir> writes somewhere else.
set -uo pipefail
cd "$(dirname "$0")" && . ./_domain-lib.sh
# WB_TRACK_LIFT (Settings > Waybar > Contrast > Ring tracks, 0-0.5): a glyph-coloured circle laid
# over the dim track so it shows on the dark pill; 0 / unset = the plain track (2026-12-10).
. "${WAYBAR_LOOK_ENV:-$HOME/.config/waybar/look.env}" 2>/dev/null

kind=${1:-ram}
DIR="${RING_DIR:-${XDG_RUNTIME_DIR:-/tmp}/waybar-rings}"
mkdir -p "$DIR"
hide_ring() { echo "$DIR/none.svg"; exit 0; }   # never created: see the header

# --- glyphs (XML character references: no literal PUA glyphs in this file) --
G_RAM='&#xF035B;'     # nf-md-memory
G_TEMP='&#xF2C9;'     # nf-fa-thermometer-half
G_FAN='&#xF0210;'     # nf-md-fan
G_BRIGHT='&#xF00DF;'  # nf-md-brightness_6
G_WIFI='&#xF05A9;'    # nf-md-wifi
G_WIFIOFF='&#xF05AA;' # nf-md-wifi_off
G_WIRED='&#xF0200;'   # nf-md-ethernet
G_BT='&#xF00AF;'      # nf-md-bluetooth
G_BTCONN='&#xF00B1;'  # nf-md-bluetooth_connect
G_BTOFF='&#xF00B2;'   # nf-md-bluetooth_off (the crossed-out icon)
G_AI='&#xF06A9;'      # nf-md-robot
G_VOL='&#xF028;'      # nf-fa-volume-up
G_MUTE='&#xF0581;'    # nf-md-volume_off (crossed-out speaker)
G_WORK='&#xF051F;'    # nf-md-timer_sand
G_BREAK='&#xF0176;'   # nf-md-coffee
G_PAUSE='&#xF03E4;'   # nf-md-pause

# INK CENTRING (2026-12-09). text-anchor="middle" centres a glyph's advance
# CELL, but these Material/FA glyphs draw wider than their cell and spill to
# the right, so they sat up to 2 px right of the ring's centre. ink_dx = how
# far the ink's bounding-box centre sits right of x at font-size 11 (SVG
# units, measured with rsvg-convert); it scales with the size. Vertical
# offsets measured under 0.3 units, so only x is corrected. Re-measure when a
# glyph is added: render it alone, take the ink bbox centre minus 12.
ink_dx() {
  case "$1" in
    "$G_RAM"|"$G_BTCONN"|"$G_MUTE") echo 0.82 ;;
    "$G_FAN")    echo 2.20 ;;
    "$G_BRIGHT") echo 1.88 ;;
    "$G_WIFI")   echo 1.62 ;;
    "$G_WIFIOFF") echo 1.70 ;;
    "$G_WIRED"|"$G_BREAK") echo 1.28 ;;
    "$G_BTOFF")  echo 0.38 ;;
    "$G_AI")     echo 1.75 ;;
    "$G_VOL")    echo 3.05 ;;
    *)           echo 0 ;;      # temp, bt, hourglass, pause: already centred
  esac
}
# glyph_x <glyph> <font-size> -> the text x that puts the ink centre at 12
glyph_x() { awk -v d="$(ink_dx "$1")" -v s="$2" 'BEGIN{printf "%.2f", 12 - d * s / 11}'; }
# glyph_y: OPTICAL lift. The robot's box is centred, but its thin antenna fills
# the top and the solid head sits ~1 unit low, so it read as sunk in the ring.
glyph_y() { case "$1" in "$G_AI") awk -v s="$2" 'BEGIN{printf "%.2f", 12 - 0.6 * s / 11}' ;; *) echo 12 ;; esac; }

# ring <value 0-100> <arc colour> <glyph> <glyph colour>  -> writes $DIR/$kind.svg
ring() {
  local v=$1 col=$2 glyph=$3 gcol=$4 tmp
  (( v < 0 )) && v=0; (( v > 100 )) && v=100
  # r = 9.5 in a 24-unit box -> circumference 59.69
  local dash
  dash=$(awk -v v="$v" 'BEGIN{printf "%.2f", 59.69 * v / 100}')
  tmp="$DIR/.$kind.$$.svg"
  local gx gy; gx=$(glyph_x "$glyph" 11); gy=$(glyph_y "$glyph" 11)
  local lift=""
  [[ ${WB_TRACK_LIFT:-0} =~ ^0*\.?0*$ ]] ||
    lift="<circle cx=\"12\" cy=\"12\" r=\"9.5\" fill=\"none\" stroke=\"$gcol\" stroke-width=\"2.2\" stroke-opacity=\"$WB_TRACK_LIFT\"/>"
  cat >"$tmp" <<SVG
<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
  <circle cx="12" cy="12" r="9.5" fill="none" stroke="$RING_TRACK" stroke-width="2.2"/>
  $lift
  <circle cx="12" cy="12" r="9.5" fill="none" stroke="$col" stroke-width="2.2"
          stroke-linecap="round" stroke-dasharray="$dash 59.69"
          transform="rotate(-90 12 12)"/>
  <text x="$gx" y="$gy" text-anchor="middle" dominant-baseline="central"
        font-family="JetBrainsMono Nerd Font" font-size="11" fill="$gcol">$glyph</text>
</svg>
SVG
  mv -f "$tmp" "$DIR/$kind.svg"
  printf '%s\n' "$DIR/$kind.svg"
}

# glyph <glyph> <colour> -> writes $DIR/$kind.svg with ONLY the glyph (no
# track, no arc), same 24-unit box so it lines up with the rings. Used where
# there is no number to draw (Bluetooth with no battery device, or off).
glyph() {
  local tmp="$DIR/.$kind.$$.svg" gx gy
  gx=$(glyph_x "$1" 15); gy=$(glyph_y "$1" 15)
  cat >"$tmp" <<SVG
<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
  <text x="$gx" y="$gy" text-anchor="middle" dominant-baseline="central"
        font-family="JetBrainsMono Nerd Font" font-size="15" fill="$2">$1</text>
</svg>
SVG
  mv -f "$tmp" "$DIR/$kind.svg"
  printf '%s\n' "$DIR/$kind.svg"
}

# severity <value> <warn at> <crit at> [resting colour] -> arc colour
severity() {
  if   (( $1 >= $3 )); then printf '%s' "$RING_CRIT"
  elif (( $1 >= $2 )); then printf '%s' "$RING_WARN"
  else                      printf '%s' "${4:-$RING_FG}"; fi
}
# sevring <value> <SEV_x thresholds> <resting arc colour> <glyph> <resting glyph colour>
# The arc AND the glyph take amber / red together (2026-12-09); the number's class comes from
# the same SEV_x table in sysinfo.sh / ai-usage.sh, so all three agree.
sevring() {
  local w c col gcol; read -r w c <<< "$2"
  col=$(severity "$1" "$w" "$c" "$3")
  gcol=$5; (( $1 >= w )) && gcol=$col
  ring "$1" "$col" "$4" "$gcol"
}

case "$kind" in
  ram)
    v=$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{printf "%d", (t-a)*100/t}' /proc/meminfo)
    v=${RING_FORCE:-$v}
    sevring "$v" "$SEV_RAM" "$RING_SYS" "$G_RAM" "$RING_FG"
    tip_load sys "RAM ${v}% used"          # the number's card (sysinfo.sh tip_save)
    ;;

  fan)
    # NBFC's TARGET speed for the CPU fan (the first fan it lists). The
    # measured "Current Fan Speed" reads 0 on this laptop because the selected
    # NBFC profile is for another model (current-state known issue #1), so the
    # target is the only honest percentage there is. Native client, ~5 ms.
    v=$(nbfc status 2>/dev/null | awk -F: '/Target Fan Speed/{printf "%d", $2; exit}')
    if [ -z "$v" ]; then
      ring 0 "$RING_MUTED" "$G_FAN" "$RING_MUTED"; echo "Fan: nbfc not readable"
    else
      v=${RING_FORCE:-$v}
      sevring "$v" "$SEV_FAN" "$RING_SYS" "$G_FAN" "$RING_FG"
      tip_load sys "CPU fan target ${v}% (nbfc profile unverified)"
    fi
    ;;

  temp)
    t=$(cat /sys/devices/platform/coretemp.0/hwmon/hwmon*/temp1_input 2>/dev/null | head -1)
    c=$(( ${t:-0} / 1000 )); c=${RING_FORCE_C:-$c}      # RING_FORCE_C: test a temperature
    # the arc spans 30-100 °C, so an idle laptop isn't drawn half full
    v=$(( (c - 30) * 100 / 70 )); v=${RING_FORCE:-$v}
    # colour by °C (SEV_TEMP), length by v: arc + glyph together
    read -r tw tc <<< "$SEV_TEMP"; col=$(severity "$c" "$tw" "$tc" "$RING_SYS")
    gcol=$RING_FG; (( c >= tw )) && gcol=$col
    ring "$v" "$col" "$G_TEMP" "$gcol"
    tip_load sys "CPU package ${c}°C"
    ;;

  ai)
    F="${XDG_STATE_HOME:-$HOME/.local/state}/ai-usage/claude.json"
    # muted whenever ai-usage.sh shows its grey "–" (2026-12-10): ok:false (offline, token
    # expired) or a cache over 6 h old (its DEAD, e.g. after a night off) -- the cached
    # percentage would disagree with the text beside it
    IFS=$'\t' read -r p upd < <(jq -r 'select(.ok == true)
      | [(.windows.session.percent // "-" | if . == "-" then . else floor end),
         (.updated_at // "-")] | @tsv' "$F" 2>/dev/null)
    [ "${p:--}" = - ] && p=""
    ut=$(date -d "${upd:-x}" +%s 2>/dev/null) || p=""
    [ -n "$p" ] && (( $(date +%s) - ut > 21600 )) && p=""
    if [ -z "$p" ]; then
      ring 0 "$RING_MUTED" "$G_AI" "$RING_MUTED"
      if [ -f "$F" ]; then tip_load ai "Claude usage unavailable"   # its card says why
      else echo "Claude usage: no data yet"; fi
    else
      p=${RING_FORCE:-$p}
      sevring "$p" "$SEV_AI" "$RING_CLAUDE" "$G_AI" "$RING_CLAUDE"   # Claude colour; SEV_AI = ai-usage.sh's 60/85
      tip_load ai "Claude session ${p}% used"   # ai-usage.sh's card
    fi
    ;;

  vol)
    raw=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null)
    v=$(printf '%s' "$raw" | awk '{printf "%d", $2 * 100}'); v=${v:-0}
    if printf '%s' "$raw" | grep -q MUTED; then
      ring "$v" "$RING_MUTED" "$G_MUTE" "$RING_MUTED"; echo "Volume ${v}% (muted)"
    else
      # the bar allows up to 150%: the ring fills at 100 and turns amber above it
      v=${RING_FORCE:-$v}
      col=$RING_FG; (( v > 100 )) && col=$RING_WARN
      ring "$v" "$col" "$G_VOL" "$RING_FG"; echo "Volume ${v}%"
    fi
    ;;

  pomo)
    T="${XDG_DATA_HOME:-$HOME/.local/share}/taskbar/tasks.json"
    IFS=$'\t' read -r active phase state dur rem ends boot < <(
      jq -r '.pomodoro // {} | [(.active // false), (.phase // "work"), (.cd_state // "idle"),
             (.cd_duration // 0), (.cd_remaining // 0), (.cd_ends_at // "-"),
             (.boot // "-")] | @tsv' "$T" 2>/dev/null)
    [ "${ends:--}" = - ] && ends=""
    [ "${active:-false}" = true ] && [ "${dur:-0}" -gt 0 ] || hide_ring
    # left over from before a restart: pomoctl ends it within a second (pomodoro_core
    # rebooted()), so never draw it -- that one frame was the ring stuck at login
    bid=$(tr -d - < /proc/sys/kernel/random/boot_id 2>/dev/null)
    [ "${boot:--}" != - ] && [ -n "$bid" ] && [ "$boot" != "$bid" ] && hide_ring
    if [ "$state" = running ] && [ -n "$ends" ]; then
      left=$(( $(date -d "$ends" +%s 2>/dev/null || date +%s) - $(date +%s) ))
    else
      left=$rem
    fi
    (( left < 0 )) && left=0
    # the ring EMPTIES as the segment runs out: it shows the time that is left
    v=$(( left * 100 / dur )); v=${RING_FORCE:-$v}
    case "$phase" in
      short) col=$RING_SHORT; g=$G_BREAK ;;
      long)  col=$RING_LONG;  g=$G_BREAK ;;
      *)     col=$RING_WORK;  g=$G_WORK ;;
    esac
    [ "$state" = running ] || { col=$RING_MUTED; g=$G_PAUSE; }
    ring "$v" "$col" "$g" "$col"
    # the number's card (pomoctl --follow saves it, 2026-12-10); this line if it hasn't yet
    tip_load pomo "$(printf '%s · %d:%02d left' "$phase" $(( left / 60 )) $(( left % 60 )))"
    ;;

  bright)
    B=/sys/class/backlight/intel_backlight
    read -r cur < "$B/brightness"; read -r max < "$B/max_brightness"
    v=$(( cur * 100 / (max > 0 ? max : 1) )); v=${RING_FORCE:-$v}
    ring "$v" "$RING_FG" "$G_BRIGHT" "$RING_FG"
    echo "Brightness ${v}%"
    ;;

  wifi)
    # link quality out of 70 (iwlwifi) from /proc/net/wireless: no fork of nmcli
    q=$(awk '/^ *wl/{print int($3); exit}' /proc/net/wireless 2>/dev/null)
    if [ -n "$q" ] && [ "$q" -gt 0 ] 2>/dev/null; then
      v=$(( q * 100 / 70 )); (( v > 100 )) && v=100; v=${RING_FORCE:-$v}
      col=$RING_FG; (( v < 30 )) && col=$RING_WARN
      ring "$v" "$col" "$G_WIFI" "$RING_FG"; echo "Wi-Fi signal ${v}%"
    elif grep -qs up /sys/class/net/en*/operstate; then
      ring 100 "$RING_FG" "$G_WIRED" "$RING_FG"; echo "Wired"
    else
      ring 0 "$RING_MUTED" "$G_WIFIOFF" "$RING_MUTED"; echo "Offline"
    fi
    ;;

  bt)
    # off -> crossed-out glyph; on + a battery device (UPower) -> ring = its
    # charge (headset preferred, as headset.sh); on without one -> glyph only
    if ! timeout 2 bluetoothctl show 2>/dev/null | grep -q 'Powered: yes'; then
      glyph "$G_BTOFF" "$RING_MUTED"; echo "Bluetooth off"; exit 0
    fi
    best="" name="" kindp=9
    while IFS= read -r d; do
      case "$d" in *line_power*|*DisplayDevice*) continue ;; esac
      info=$(upower -i "$d" 2>/dev/null) || continue
      pct=$(awk '/percentage:/{gsub(/%/,"",$2); print int($2); exit}' <<<"$info")
      [ -n "$pct" ] || continue
      k=1; grep -Eq '^ *(headset|headphones)$' <<<"$info" && k=0
      if (( k < kindp )); then
        kindp=$k; best=$pct; name=$(awk -F': +' '/^ *model:/{print $2; exit}' <<<"$info")
      fi
    done < <(upower -e 2>/dev/null)
    if [ -n "$best" ]; then
      v=${RING_FORCE:-$best}
      col=$RING_FG; (( v < 30 )) && col=$RING_WARN; (( v < 15 )) && col=$RING_CRIT
      ring "$v" "$col" "$G_BT" "$RING_FG"; echo "${name:-Device} battery ${v}%"
    elif timeout 2 bluetoothctl devices Connected 2>/dev/null | grep -q .; then
      glyph "$G_BTCONN" "$RING_FG"; echo "Bluetooth: connected"
    else
      glyph "$G_BT" "$RING_FG"; echo "Bluetooth on"
    fi
    ;;

  *) echo "ring.sh: unknown ring '$kind'" >&2; exit 1 ;;
esac
