#!/usr/bin/env bash
# NIGHT LIGHT — blue-light filter (hyprsunset), its saved choices and its schedule.
#
#   nightlight.sh               -> Waybar JSON (read layer, the brightness icon)
#   nightlight.sh toggle        -> on <-> off
#   nightlight.sh power on|off  -> on / off (also true|false: Settings' switch)
#   nightlight.sh is-on         -> prints true / false
#   nightlight.sh set K         -> save the warm temperature (1500-6000) and show it (turns on)
#   nightlight.sh dim PCT       -> save the dimming (hyprsunset gamma 40-100 %); live when on
#   nightlight.sh step +|-      -> warmer / cooler by $STEP K (saved too)
#   nightlight.sh apply         -> after Settings wrote state.json: show it if on; start / stop
#                                  / nudge the schedule watcher
#   nightlight.sh peek|unpeek   -> hold to compare: true colours while held, then back
#   nightlight.sh get           -> one JSON line: saved choices + what the screen shows now
#   nightlight.sh login         -> exec-once: start the watcher if a schedule is set
#   nightlight.sh watch         -> the schedule watcher (one at a time)
#
# Saved choices: ~/.local/state/nightlight/state.json (NIGHTLIGHT_STATE for tests), written here
# with jq and by Settings › Night light; the model is controlpanel/nightlight_model.py. Whether it
# is ON lives in the hyprsunset daemon (driven over `hyprctl hyprsunset`), not in the file, so
# every session starts neutral unless the schedule says otherwise.
#
# hyprsunset 0.4.0 facts (read in its source, 2026-12-12):
#   - started bare with no profiles it applies 6000 K, so the daemon is started with -i (neutral)
#   - `identity` drops the colour matrix but NOT gamma (ctm = matrix x gamma): off also sets
#     gamma 100, or a dimmed screen would stay dim
#   - IPC gamma is in percent; it reads its own config only at start
# The schedule is our own watcher, not hyprsunset profiles: changing a profile needs a daemon
# restart (a flash of neutral, and a manual on/off is lost), and the watcher reads state.json
# every time, so a new warmth needs nothing.
#
# Everything that changes the screen is skipped without hyprsunset (the read layer still draws).
set -uo pipefail
SELF=$(readlink -f "$0")
cd "$(dirname "$0")" && . ./_domain-lib.sh

NEUTRAL=6500
K_MIN=1500
K_MAX=6000
DIM_MIN=40
STEP=500
STATEFILE="${NIGHTLIGHT_STATE:-$HOME/.local/state/nightlight/state.json}"
RUN="${XDG_RUNTIME_DIR:-/tmp}"
WATCH_PID="$RUN/nightlight-watch.pid"

HAVE_SUNSET=1
command -v hyprsunset >/dev/null 2>&1 || HAVE_SUNSET=0

# --- saved choices ---------------------------------------------------------
# cfg KEY DEFAULT -> the saved value as text (booleans may be saved as "true" strings)
cfg() {
  local v
  v=$(jq -r --arg k "$1" '.[$k] // empty | tostring' "$STATEFILE" 2>/dev/null)
  printf '%s' "${v:-$2}"
}
num() {   # num VALUE DEFAULT MIN MAX -> an integer in range
  local v=${1%%.*}
  case "$v" in ''|*[!0-9]*) v=$2 ;; esac
  [ "$v" -lt "$3" ] && v=$3
  [ "$v" -gt "$4" ] && v=$4
  printf '%s' "$v"
}
warm_k() { num "$(cfg warm_k 3500)" 3500 "$K_MIN" "$K_MAX"; }
dim_pct() { num "$(cfg dim 100)" 100 "$DIM_MIN" 100; }
sched_set() { [ "$(cfg schedule false)" = true ]; }

# save KEY JSON-VALUE: one key, atomic; a broken file is left as it is
save() {
  local cur tmp
  mkdir -p "$(dirname "$STATEFILE")"
  cur=$(cat "$STATEFILE" 2>/dev/null); [ -n "$cur" ] || cur='{}'
  tmp="$STATEFILE.nl-tmp.$$"
  if printf '%s' "$cur" | jq --arg k "$1" --argjson v "$2" '.[$k] = $v' > "$tmp" 2>/dev/null; then
    mv -f "$tmp" "$STATEFILE"
  else
    rm -f "$tmp"
  fi
}

# --- the daemon ------------------------------------------------------------
# current temperature from the daemon; empty if it is not running
cur_temp() {
  # only a bare number counts: with the daemon down hyprctl prints "Couldn't connect to
  # /run/user/1000/hypr/<sig>/.hyprsunset.sock", and stripping that to its digits gave a
  # 49-digit "temperature" that read as ON (2026-12-10)
  local t
  pgrep -x hyprsunset >/dev/null 2>&1 || return 0
  t=$(hyprctl hyprsunset temperature 2>/dev/null | tr -d '[:space:]')
  case "$t" in ''|*[!0-9]*) return 0 ;; esac
  printf '%s' "$t"
}
cur_gamma() {
  local g
  pgrep -x hyprsunset >/dev/null 2>&1 || return 0
  g=$(hyprctl hyprsunset gamma 2>/dev/null | tr -d '[:space:]')
  g=${g%%.*}
  case "$g" in ''|*[!0-9]*) return 0 ;; esac
  printf '%s' "$g"
}
is_on() { local t; t=$(cur_temp); [ -n "$t" ] && [ "$t" -lt "$NEUTRAL" ]; }

ensure_daemon() {
  [ -n "$(cur_temp)" ] && return 0
  # -t 6500 -i: start neutral AND report 6500 (off). Bare, it applies its 6000 K default; with
  # -i alone it reports 6000, which reads as ON if the next command is lost.
  pgrep -x hyprsunset >/dev/null 2>&1 || setsid -f hyprsunset -t "$NEUTRAL" -i >/dev/null 2>&1
  # wait for its IPC socket, not just the process: hyprsunset creates the socket only after it
  # has connected to Wayland, so a command sent as soon as pgrep sees it was lost (2026-12-12)
  for _ in $(seq 30); do
    [ -n "$(cur_temp)" ] && return 0
    sleep 0.1
  done
  return 1
}

show_on() {   # show_on KELVIN DIM
  ensure_daemon || return 1
  hyprctl hyprsunset temperature "$1" >/dev/null 2>&1
  hyprctl hyprsunset gamma "$2" >/dev/null 2>&1
}

show_off() {
  pgrep -x hyprsunset >/dev/null 2>&1 || return 0          # no daemon = already neutral
  # identity alone leaves `temperature` reporting the old warm value, so the filter read as
  # still ON (2026-12-10): record neutral first, then drop the matrix, then undo any dimming
  hyprctl hyprsunset temperature "$NEUTRAL" >/dev/null 2>&1
  hyprctl hyprsunset identity >/dev/null 2>&1
  hyprctl hyprsunset gamma 100 >/dev/null 2>&1
}

bar() { pkill -RTMIN+17 -x waybar 2>/dev/null; true; }

# --- the schedule watcher --------------------------------------------------
# hhmm_min VALUE DEFAULT -> minutes after midnight; anything but H:MM / HH:MM gives DEFAULT
# (a bad value in $(( )) is a fatal error that ended the watcher, 2026-12-12)
hhmm_min() {
  local v=$1 h m
  [[ "$v" =~ ^([01]?[0-9]|2[0-3]):([0-5][0-9])$ ]] || v=$2
  h=${v%%:*}; m=${v#*:}
  printf '%s' $(( 10#$h * 60 + 10#$m ))
}
# sched_now -> on|off for this minute (nightlight_model.scheduled_on is the same rule)
sched_now() {
  local now on off
  now=$(( 10#$(date +%H) * 60 + 10#$(date +%M) ))
  on=$(hhmm_min "$(cfg on_at 21:00)" 21:00)
  off=$(hhmm_min "$(cfg off_at 07:00)" 07:00)
  if [ "$on" -eq "$off" ]; then echo off
  elif [ "$on" -lt "$off" ]; then
    { [ "$now" -ge "$on" ] && [ "$now" -lt "$off" ]; } && echo on || echo off
  else
    { [ "$now" -ge "$on" ] || [ "$now" -lt "$off" ]; } && echo on || echo off
  fi
}

watcher_pid() {   # the live watcher's pid, checked against its command line (pid reuse)
  local p
  p=$(cat "$WATCH_PID" 2>/dev/null) || return 1
  case "$p" in ''|*[!0-9]*) return 1 ;; esac
  tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q "nightlight.sh watch" || return 1
  printf '%s' "$p"
}

watch_loop() {
  exec 8>"$RUN/nightlight-watch.lock"
  flock -w 3 8 || exit 0                         # one watcher; -w: a stopping one may still hold it
  printf '%s' "$$" > "$WATCH_PID"
  local last="" want sp=""
  trap '[ -n "$sp" ] && kill "$sp" 2>/dev/null' USR1          # `apply` nudges: check now
  trap '[ -n "$sp" ] && kill "$sp" 2>/dev/null; rm -f "$WATCH_PID"; exit 0' TERM INT
  while sched_set; do
    # our Hyprland gone (session ended, or crashed: then its dir may stay) -> stop
    hyprctl version >/dev/null 2>&1 || break
    want=$(sched_now)
    # Act only when the schedule's answer CHANGES, so on/off by hand holds until the next
    # scheduled time. First pass: only turn on (switching a schedule on at noon must not turn
    # off a night light someone just put on).
    if [ "$want" != "$last" ]; then
      if [ "$want" = on ]; then show_on "$(warm_k)" "$(dim_pct)"
      elif [ -n "$last" ]; then show_off
      fi
      bar
      last=$want
    fi
    sleep 30 & sp=$!
    wait "$sp" 2>/dev/null
    sp=""
  done
  rm -f "$WATCH_PID"
}

start_watcher() {
  [ "$HAVE_SUNSET" = 1 ] || return 0
  local p
  if p=$(watcher_pid); then kill -USR1 "$p" 2>/dev/null
  else setsid -f "$SELF" watch >/dev/null 2>&1 </dev/null
  fi
}
stop_watcher() { local p; p=$(watcher_pid) && kill "$p" 2>/dev/null; rm -f "$WATCH_PID"; true; }

case "${1:-}" in
  toggle|power|set|dim|step|apply|peek|unpeek|login|watch)
    [ "$HAVE_SUNSET" = 1 ] || {
      # still save the choice, so Settings and the popover keep it for when it is installed
      case "$1" in
        set) save warm_k "$(num "${2:-}" "$(warm_k)" "$K_MIN" "$K_MAX")" ;;
        dim) save dim "$(num "${2:-}" "$(dim_pct)" "$DIM_MIN" 100)" ;;
      esac
      exit 0
    } ;;
esac

case "${1:-}" in
  toggle)
    if is_on; then show_off; else show_on "$(warm_k)" "$(dim_pct)"; fi
    bar; exit 0 ;;
  power)
    case "${2:-}" in
      on|true|1) show_on "$(warm_k)" "$(dim_pct)" ;;
      off|false|0) show_off ;;
      *) echo "usage: nightlight.sh power on|off" >&2; exit 2 ;;
    esac
    bar; exit 0 ;;
  is-on)
    is_on && echo true || echo false
    exit 0 ;;
  set)
    k=$(num "${2:-}" "$(warm_k)" "$K_MIN" "$K_MAX")
    save warm_k "$k"
    show_on "$k" "$(dim_pct)"
    bar; exit 0 ;;
  dim)
    d=$(num "${2:-}" "$(dim_pct)" "$DIM_MIN" 100)
    save dim "$d"
    is_on && hyprctl hyprsunset gamma "$d" >/dev/null 2>&1
    exit 0 ;;
  step)
    t=$(cur_temp); t=${t:-$NEUTRAL}
    is_on || t=$(warm_k)
    case "${2:-+}" in
      +|warmer) t=$(( t - STEP )) ;;   # warmer == lower kelvin
      -|cooler) t=$(( t + STEP )) ;;
    esac
    [ "$t" -lt "$K_MIN" ] && t=$K_MIN
    if [ "$t" -gt "$K_MAX" ]; then show_off
    else save warm_k "$t"; show_on "$t" "$(dim_pct)"
    fi
    bar; exit 0 ;;
  apply)
    is_on && show_on "$(warm_k)" "$(dim_pct)"
    if sched_set; then start_watcher; else stop_watcher; fi
    bar; exit 0 ;;
  peek)     # true colours while a "compare" button is held; the warm temperature stays recorded
    if is_on; then
      hyprctl hyprsunset identity >/dev/null 2>&1
      hyprctl hyprsunset gamma 100 >/dev/null 2>&1
    fi
    exit 0 ;;
  unpeek)
    is_on && show_on "$(cur_temp)" "$(dim_pct)"
    exit 0 ;;
  get)
    on=false; is_on && on=true
    t=$(cur_temp); g=$(cur_gamma)
    w=false; watcher_pid >/dev/null && w=true
    cur=$(cat "$STATEFILE" 2>/dev/null); [ -n "$cur" ] || cur='{}'
    printf '%s' "$cur" | jq -c --argjson avail "$([ "$HAVE_SUNSET" = 1 ] && echo true || echo false)" \
        --argjson on "$on" --arg k "$t" --arg g "$g" --argjson w "$w" \
        '{warm_k: 3500, dim: 100, schedule: false, on_at: "21:00", off_at: "07:00"} + .
         + {available: $avail, on: $on, kelvin: $k, gamma: $g, watcher: $w}' 2>/dev/null \
      || printf '{"available": false, "on": %s}\n' "$on"
    exit 0 ;;
  login)     # a watcher still running here belongs to an older session: replace it
    sched_set && { stop_watcher; start_watcher; }
    exit 0 ;;
  watch)
    watch_loop
    exit 0 ;;
esac

# --- read layer ---------------------------------------------------------
# Since 2026-12-10 this module IS the brightness item's icon: the backlight module right after
# it shows only the number (bar-look.py). Night light off -> the brightness glyph for the level
# (Waybar's own 3-step rule: percent / 33); on -> a moon, amber (style.css). No separate sun /
# moon next to the brightness any more. Measured markup from look.env (wb_icon), plus a 1-px
# space so the icon keeps its gap to the number in the next module (bt.sh big_end).
. "${WAYBAR_LOOK_ENV:-$HOME/.config/waybar/look.env}" 2>/dev/null
command -v wb_icon >/dev/null || wb_icon() { printf "<span size='130%%'>%s</span> " "$1"; }
icon() { wb_icon "$1"; printf "<span size='1'> </span>"; }

BL=/sys/class/backlight/intel_backlight
pct=$(( $(cat "$BL/brightness" 2>/dev/null || echo 0) * 100 / $(cat "$BL/max_brightness" 2>/dev/null || echo 1) ))
LEVELS=($'\U000f00de' $'\U000f00df' $'\U000f00e0')     # bar-look.py ICONS["bright"]
i=$(( pct / 33 )); [ "$i" -gt 2 ] && i=2
BRIGHT=${LEVELS[$i]}
MOON=$'\U000f0594'                                      # ICONS["night"]

t=""
[ "$HAVE_SUNSET" = 1 ] && t=$(cur_temp)

KW=11   # "Night light" is the longest key
tt="$(hdr 'Brightness')${nl}${nl}$(row Level "${pct}%")${nl}"
if [ "$HAVE_SUNSET" = 0 ]; then
  tt+="$(row 'Night light' 'not installed')${nl}${nl}$(dim 'scroll: brightness ±5%')"
  emit "$(icon "$BRIGHT")" "$tt" "off"
elif [ -n "$t" ] && [ "$t" -lt "$NEUTRAL" ]; then
  tt+="$(row 'Night light' "on · ${t}K")${nl}${nl}$(dim 'click: night light off · right-click: adjust · scroll: brightness')"
  emit "$(icon "$MOON")" "$tt" "on"
else
  tt+="$(row 'Night light' 'off')${nl}${nl}$(dim 'click: night light on · right-click: adjust · scroll: brightness')"
  emit "$(icon "$BRIGHT")" "$tt" "off"
fi
