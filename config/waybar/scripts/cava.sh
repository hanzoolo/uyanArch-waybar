#!/usr/bin/env bash
# Cava visualiser INSIDE the media capsule — `custom/cava`, the sibling of the
# mpris leader in group/media-now. It is not a bar module of its own: it only
# ever renders next to the player name, inside the media capsule's ground.
#
# Waybar runs this ONCE and reads stdout continuously (the module has no
# `interval`). One line per frame:
#
#   * bar glyphs (U+2581..U+2588)  while a player is actually PLAYING (see
#                                  media_playing: a browser's MPRIS status alone
#                                  can't be trusted with several tabs)
#   * an empty line                otherwise -> Waybar hides the module, so a
#                                  paused capsule is just the player name and a
#                                  capsule with no player disappears entirely
#
# cava (the user's own /usr/bin/cava) is started only while something is
# playing and killed as soon as it stops, so nothing holds the sink monitor
# open — that matters on Bluetooth output, which never idles while captured.
#
# The tuning is READ FROM ~/.config/cava/config (that file is never modified);
# only the parts the bar needs are overridden here: raw ascii output, a small
# bar count, and the input source, which is resolved to the CURRENT default
# sink's monitor so the visualiser follows Bluetooth / HDMI / speaker switches.
set -uo pipefail

BARS=10
FRAMERATE=25
SINK_RECHECK=5                       # outer iterations between sink lookups
USER_CFG="${XDG_CONFIG_HOME:-$HOME/.config}/cava/config"
RT="${XDG_RUNTIME_DIR:-/tmp}"
CONF="$RT/waybar-cava.$$.conf"     # per-instance: a stale copy of this script
FIFO="$RT/waybar-cava.$$.fifo"     # must never share the fifo with a live one

# one glyph per cava level 0..7 (U+2581..U+2588)
GLYPHS=$(printf '▁▂▃▄▅▆▇█')

CAVA_PID=""
sink=""

cleanup() {
  [ -n "$CAVA_PID" ] && kill "$CAVA_PID" 2>/dev/null
  rm -f "$FIFO" "$CONF"
}
trap cleanup EXIT
# a bare `trap cleanup TERM` would run cleanup and then CARRY ON looping —
# the handler has to exit, or the script outlives the Waybar that spawned it
trap 'cleanup; exit 0' INT TERM HUP PIPE

# value of `key` in the user's cava config, or a fallback
cfgval() {
  local key="$1" def="$2" v=""
  [ -r "$USER_CFG" ] && v=$(sed -n "s/^[[:space:]]*${key}[[:space:]]*=[[:space:]]*//p" \
                            "$USER_CFG" | head -1 | tr -d "'\"[:space:]")
  printf '%s' "${v:-$def}"
}

write_conf() {
  cat > "$CONF" <<CFG
[general]
bars = $BARS
framerate = $FRAMERATE
autosens = $(cfgval autosens 1)
[input]
method = pulse
source = $1
[output]
method = raw
raw_target = /dev/stdout
data_format = ascii
ascii_max_range = 7
bar_delimiter = 59
frame_delimiter = 10
[smoothing]
noise_reduction = $(cfgval noise_reduction 85)
monstercat = $(cfgval monstercat 1)
gravity = $(cfgval gravity 120)
CFG
}

start_cava() {
  sink=$(pactl get-default-sink 2>/dev/null)
  [ -n "$sink" ] || return 1
  write_conf "${sink}.monitor"
  [ -p "$FIFO" ] || { rm -f "$FIFO"; mkfifo -m 600 "$FIFO"; }
  exec 3<> "$FIFO"                   # read+write: never EOFs, never blocks
  cava -p "$CONF" > "$FIFO" 2>/dev/null &
  CAVA_PID=$!
}

stop_cava() {
  [ -n "$CAVA_PID" ] && kill "$CAVA_PID" 2>/dev/null
  CAVA_PID=""
  exec 3<&- 2>/dev/null
}

# Is something really playing? MPRIS first: ANY player (`-a`), not only the one
# playerctld last saw. Then the fallback (2026-12-11): a browser exposes ONE
# MPRIS player for all its tabs, and Floorp/Firefox keep it on the tab that
# last STARTED playing, which stays "Paused" while another tab plays on. So
# also count an uncorked audio stream from a process that owns an MPRIS
# player, matched by PID (or binary name, for sandboxed apps).
media_playing() {
  playerctl -a status 2>/dev/null | grep -qx Playing && return 0
  local owners
  owners=$(busctl --user list --no-legend 2>/dev/null | awk '
    $1 ~ /^org\.mpris\.MediaPlayer2\./ && $1 != "org.mpris.MediaPlayer2.playerctld" { print $2, $3 }')
  [ -n "$owners" ] || return 1
  pactl -f json list sink-inputs 2>/dev/null | jq -e --arg o "$owners" '
    ($o | split("\n") | map(split(" "))) as $own
    | any(.[]; .corked == false
        and (.properties["application.process.id"] as $p
             | .properties["application.process.binary"] as $b
             | any($own[]; .[0] == $p or .[1] == $b)))' >/dev/null 2>&1
}

last="__init__"
emit() {                             # print only on change: an idle capsule
  [ "$1" = "$last" ] && return       # must not wake Waybar 25 times a second
  last="$1"
  # A dead Waybar closes the read end. Without this the script (and its cava,
  # which would hold the sink monitor open) survives every Waybar restart.
  printf '%s\n' "$1" 2>/dev/null || exit 0
}

bars() {                             # "7;3;0;…" -> block glyphs
  local f=${1//;/} out="" i
  for (( i = 0; i < ${#f}; i++ )); do out+="${GLYPHS:${f:i:1}:1}"; done
  printf '%s' "$out"
}

tick=0
while :; do
  if media_playing; then
    if [ -z "$CAVA_PID" ]; then
      start_cava || { emit ""; sleep 1; continue; }
    elif (( tick % SINK_RECHECK == 0 )) \
         && [ "$(pactl get-default-sink 2>/dev/null)" != "$sink" ]; then
      stop_cava; start_cava || { emit ""; sleep 1; continue; }
    fi
    # ~1 s worth of frames, then re-check the player (one playerctl per second)
    for (( n = 0; n < FRAMERATE; n++ )); do
      if IFS= read -r -t 1 -u 3 frame && [ -n "$frame" ]; then
        emit "$(bars "$frame")"
      else
        emit ""                      # cava asleep on silence / no frame
        break
      fi
    done
  else
    [ -n "$CAVA_PID" ] && stop_cava
    emit ""
    sleep 1
  fi
  tick=$(( tick + 1 ))
done
