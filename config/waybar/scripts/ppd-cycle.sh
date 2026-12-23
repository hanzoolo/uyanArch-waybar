#!/usr/bin/env bash
# Cycle the power profile: power-saver -> balanced -> performance -> (wrap).
# Bound to scroll on the Waybar custom/system domain pill.
set -eu
case "$(powerprofilesctl get 2>/dev/null)" in
  power-saver) next=balanced ;;
  balanced)    next=performance ;;
  *)           next=power-saver ;;
esac
powerprofilesctl set "$next"
pkill -RTMIN+12 waybar 2>/dev/null || true
