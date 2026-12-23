#!/usr/bin/env bash
# Quotes — where they show and which one. Shared by the bar centre (phrase.sh),
# the lock screen (hyprlock.conf label) and the notification daemon
# (quote-notify.sh). Settings > Quotes writes the state file.
#
#   quote.sh pick [--markup]        one random quote (markup: Pango-escaped, ~110 chars)
#                                   — from your lessons or quotes.txt, per "source" below
#   quote.sh enabled bar|lock|notify   exit 0 if quotes show there, 1 if not
#   quote.sh lock                   what the lock-screen label prints: a quote, or
#                                   an empty line when lock quotes are off
#   quote.sh get notify_min         a raw setting (defaults filled in)
#
# State: ~/.local/state/quotes/state.json
#   { "bar": "auto"|"always"|"never", "lock": true, "notify": true, "notify_min": 60,
#     "source": "lessons"|"both"|"quotes" }
#   source "lessons" = your own lessons (vault lessons/, ~/.config/taskbar/lessons_core.py),
#   falling back to quotes.txt while there are fewer than 5; "both" = either, half and half.
#   bar "auto" = quotes only while the bar is NOT auto-hidden (a hidden bar is
#   only revealed to check the time, so it shows the time).
# Missing file / key => those defaults.
#
# The `lock` sub-command runs inside hyprlock (cmd[update:0]): it must always
# exit 0, print exactly one line, and never block. Keep it that way.
set -u
# hyprlock runs cmd[] labels without the session locale: in the C locale bash counts
# and cuts BYTES, so trimming a long non-ASCII quote produced invalid UTF-8.
export LC_ALL=C.UTF-8

QUOTES="${QUOTES_FILE:-${XDG_DATA_HOME:-$HOME/.local/share}/waybar/quotes.txt}"
STATE="${QUOTES_STATE:-$HOME/.local/state/quotes/state.json}"
AUTOHIDE="${AUTOHIDE_STATE:-$HOME/.local/state/waybar-autohide/state.json}"
LESSONS_CORE="${LESSONS_CORE:-$HOME/.config/taskbar/lessons_core.py}"
LESSONS_MIN=5      # fewer lessons than this and "lessons" still shows quotes.txt

declare -A DEF=([bar]=auto [lock]=true [notify]=true [notify_min]=60 [source]=lessons)

get() {   # get KEY -> value as text, default when missing / unreadable
  local v
  [ -n "${1:-}" ] || return 0
  # not `// empty`: jq's // also swallows a real `false`
  v=$(jq -r --arg k "$1" 'if type == "object" and has($k) and .[$k] != null
                          then .[$k] | tostring else empty end' "$STATE" 2>/dev/null) || v=""
  printf '%s\n' "${v:-${DEF[$1]:-}}"
}

is_true() { [ "$1" = true ] || [ "$1" = 1 ]; }

enabled() {
  case "$1" in
    bar)
      case "$(get bar)" in
        always) return 0 ;;
        never)  return 1 ;;
        *)      # auto: off while the bar auto-hides ("enabled" may be a string)
                local ah
                ah=$(jq -r '.enabled // false | tostring' "$AUTOHIDE" 2>/dev/null) || ah=false
                ! is_true "$ah" ;;
      esac ;;
    lock|notify) is_true "$(get "$1")" ;;
    *) return 1 ;;
  esac
}

lesson() {   # lesson MIN -> one weighted-random lesson line, or nothing (never blocks)
  [ -f "$LESSONS_CORE" ] || return 0
  timeout 2 python3 -I "$LESSONS_CORE" pick --random --min "$1" 2>/dev/null | head -n1
}

pick() {
  local q=""
  case "$(get source)" in
    quotes) ;;
    both)   (( RANDOM % 2 )) && q=$(lesson 1) ;;
    *)      q=$(lesson "$LESSONS_MIN") ;;
  esac
  [ -n "$q" ] || q=$(grep -v '^[[:space:]]*$' "$QUOTES" 2>/dev/null | shuf -n1 2>/dev/null)
  q="${q%%$'\r'}"; q="${q%"${q##*[![:space:]]}"}"          # trim trailing space
  if [ "${1:-}" = --markup ]; then
    (( ${#q} > 110 )) && q="${q:0:109}…"
    # \& : in bash 5.2 a bare & in the replacement means "the matched text"
    q="${q//&/\&amp;}"; q="${q//</\&lt;}"; q="${q//>/\&gt;}"
  fi
  printf '%s\n' "$q"
}

case "${1:-}" in
  pick)    pick "${2:-}" ;;
  enabled) enabled "${2:-}"; exit ;;
  get)     get "${2:-}" ;;
  lock)    # hyprlock runs this once per monitor: reuse a pick from the last few
           # seconds so every screen shows the same quote.
           q=""; cache="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/quote-lock.txt"
           if enabled lock; then
             printf -v now '%(%s)T' -1
             mt=$(stat -c %Y "$cache" 2>/dev/null) || mt=0
             if (( now - mt <= 5 )) && [ -s "$cache" ]; then read -r q < "$cache"
             else q=$(pick --markup); printf '%s\n' "$q" > "$cache" 2>/dev/null; fi
           fi
           if [ -n "$q" ]; then printf '“%s”\n' "$q"; else echo; fi ;;
  *)       echo "usage: quote.sh pick [--markup] | enabled bar|lock|notify | lock | get KEY" >&2
           exit 2 ;;
esac
exit 0
