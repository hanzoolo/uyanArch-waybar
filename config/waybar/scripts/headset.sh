#!/usr/bin/env bash
# HEADSET / peripheral battery.
#
# This laptop exposes NO BAT0 (only ACAD) — see troubleshooting/battery — so
# the bar has never had a battery indicator. UPower does however report the
# Bluetooth audio device's charge, which makes the headset the only battery
# this machine actually has.
#
# Deliberately NOT the native `upower` module: that one also enumerates
# line_power_ACAD, renders its own icon set (which does not match the bar's
# Nerd Font glyph language) and its own tooltip (which does not match the
# shared _domain-lib grammar). This is a few lines instead and stays in the
# house style.
#
# Hidden (empty text) when no battery-reporting device is connected, which is
# the normal state when the headset is off.
set -uo pipefail
cd "$(dirname "$0")" && . ./_domain-lib.sh

names=() pcts=() kinds=()
while IFS= read -r d; do
  case "$d" in
    *line_power*|*DisplayDevice*) continue ;;
  esac
  info=$(upower -i "$d" 2>/dev/null) || continue
  pct=$(printf '%s\n' "$info" | awk '/percentage:/ {gsub(/%/,"",$2); print $2; exit}')
  [ -n "$pct" ] || continue
  mdl=$(printf '%s\n' "$info" | awk -F': +' '/^ *model:/ {print $2; exit}')
  knd=$(printf '%s\n' "$info" | awk '/^ *(headset|headphones|mouse|keyboard|phone|gaming-input)$/ {gsub(/ /,"",$0); print; exit}')
  names+=("${mdl:-$(basename "$d")}")
  pcts+=("$pct")
  kinds+=("${knd:-device}")
done < <(upower -e 2>/dev/null)

if (( ${#pcts[@]} == 0 )); then
  emit "" "" ""
  exit 0
fi

# prefer a headset/headphones as the one shown on the bar
lead=0
for i in "${!kinds[@]}"; do
  case "${kinds[$i]}" in headset|headphones) lead=$i; break ;; esac
done

pct=${pcts[$lead]}
pct=${pct%%.*}
name=${names[$lead]}
kind=${kinds[$lead]}

HEADPHONES=$(printf '\uf025')   # nf-fa-headphones
BATTERY=$(printf '\uf240')      # nf-fa-battery_full
case "$kind" in
  headset|headphones) icon="$HEADPHONES" ;;
  *)                  icon="$BATTERY" ;;
esac

class=""
if   (( pct < 15 )); then class="critical"
elif (( pct < 30 )); then class="warning"; fi

tt="$(hdr 'Peripheral battery')${nl}${nl}"
for i in "${!pcts[@]}"; do
  p=${pcts[$i]%%.*}
  tt+="$(row "${p}%" "${names[$i]}")${nl}"
done
tt+="${nl}$(dim 'UPower — this machine has no internal battery')"

# 2026-12-09: number only -- it sits beside the Bluetooth ring (ring.sh bt),
# which draws this battery as its arc; no separate headset/battery icon
emit "${pct}%" "${tt}" "$class"
