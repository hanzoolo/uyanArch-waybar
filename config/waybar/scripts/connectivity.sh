#!/usr/bin/env bash
# CONNECTIVITY domain pill (custom/connectivity).
#
# User intent: "is the machine online / what am I connected to" (hover) /
# "change Wi-Fi or Bluetooth" (left-click -> GTK4 connectivity panel).
#
# One indicator for every link the user manages: Wi-Fi, Ethernet, Bluetooth,
# VPN, hotspot. The Level-1 glyph is the primary uplink; "+ BT" marks an
# active Bluetooth connection.
#
# Pure read layer.
set -uo pipefail
cd "$(dirname "$0")" && . ./_domain-lib.sh

WIFI=$(printf '\uf1eb'); WIRED=$(printf '\uf0e8')
OFF=$(printf '\uf05e');  BT=$(printf '\uf294')

eth=$(nmcli -t -f TYPE,STATE,CONNECTION dev status 2>/dev/null \
        | awk -F: '$1=="ethernet" && $2=="connected"{print $3; exit}')

wifi_line=$(nmcli -t -f ACTIVE,SSID,SIGNAL dev wifi 2>/dev/null | awk -F: '$1=="yes"{print; exit}')
wifi_ssid=${wifi_line#yes:}; wifi_ssid=${wifi_ssid%:*}
wifi_sig=${wifi_line##*:}
[ -z "$wifi_line" ] && { wifi_ssid=""; wifi_sig=""; }

active=$(nmcli -t -f NAME,TYPE con show --active 2>/dev/null)
hotspot="off"; printf '%s\n' "$active" | grep -qi 'hotspot' && hotspot="on"
vpn=$(printf '%s\n' "$active" | awk -F: '$2 ~ /vpn|wireguard/{print $1; exit}')
vpn=${vpn:-off}

bt_power=$(bluetoothctl show 2>/dev/null | awk '/Powered:/{print $2; exit}')
bt_dev=$(bluetoothctl devices Connected 2>/dev/null | sed 's/^Device [0-9A-F:]* //' | paste -sd', ' -)

# --- Level 1 -----------------------------------------------------------
if [ -n "$eth" ]; then
  icon="$WIRED"; class="normal"
elif [ -n "$wifi_ssid" ]; then
  icon="$WIFI"
  if [ "${wifi_sig:-0}" -lt 45 ]; then class="weak"; else class="normal"; fi
else
  icon="$OFF"; class="disconnected"
fi
[ -n "$bt_dev" ] && icon="${icon}  ${BT}"

# --- Level 2 ---------------------------------------------------------
if [ -n "$eth" ]; then
  prim_key="Ethernet"; prim_val="● ${eth}"
elif [ -n "$wifi_ssid" ]; then
  prim_key="Wi-Fi"; prim_val="● ${wifi_ssid}  ${wifi_sig}%"
else
  prim_key="Wi-Fi"; prim_val="○ offline"
fi

bt_disp="off"
[ "$bt_power" = "yes" ] && bt_disp="on"
[ -n "$bt_dev" ]        && bt_disp="● ${bt_dev}"

tt="$(hdr Connectivity)${nl}${nl}"
tt+="$(row "$prim_key" "$prim_val")${nl}"
# if wired is primary but Wi-Fi is also up, show it dimmed underneath
if [ -n "$eth" ] && [ -n "$wifi_ssid" ]; then
  tt+="$(dim "$(row 'Wi-Fi' "${wifi_ssid}  ${wifi_sig}%")")${nl}"
fi
tt+="$(row Bluetooth "$bt_disp")${nl}"
tt+="$(row VPN "$vpn")${nl}"
tt+="$(row Hotspot "$hotspot")"

emit "$icon" "$tt" "$class"
