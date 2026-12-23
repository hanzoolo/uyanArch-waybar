#!/usr/bin/env bash
# MIC — a "you are muted" indicator, not a permanent microphone icon.
#
# The module is HIDDEN unless an application actually has a real capture
# source open. That is the whole point: a mic glyph that is always on the bar
# carries no information, but one that appears exactly when something is
# listening tells you both that you are being recorded AND whether you are
# muted while it happens.
#
#   recording, live    normal glyph
#   recording, muted   red crossed glyph   <- the case this exists for
#   nothing recording  (hidden)
#
# Monitor sources are excluded, otherwise cava.sh — which captures the output
# sink's monitor while music plays — would light this up permanently.
#
# Pure read layer; the click action toggles mute via swayosd like custom/audio.
set -uo pipefail
cd "$(dirname "$0")" && . ./_domain-lib.sh

# --- which sources are monitors (never count as "recording") ------------
monitors=" $(pactl list short sources 2>/dev/null | awk '$2 ~ /\.monitor$/ {printf "%s ", $1}')"

# --- applications holding a non-monitor source open ---------------------
apps=()
src=""
while IFS= read -r line; do
  case "$line" in
    "Source Output #"*)
      src=""
      ;;
    *"Source: "*)
      src="${line##*Source: }"
      src="${src%%[!0-9]*}"
      ;;
    *"application.name = "*)
      [ -n "$src" ] || continue
      case "$monitors" in *" $src "*) continue ;; esac
      app="${line#*application.name = }"
      app="${app%\"}"; app="${app#\"}"
      apps+=("$app")
      ;;
  esac
done < <(pactl list source-outputs 2>/dev/null)

# nothing is recording -> empty text -> the module hides itself
if (( ${#apps[@]} == 0 )); then
  emit "" "" ""
  exit 0
fi

# --- mute state + source name ------------------------------------------
vol_line=$(wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null)
muted=0
case "$vol_line" in *MUTED*) muted=1 ;; esac
vol=$(printf '%s' "$vol_line" | awk '{printf "%d", $2*100}')

src_name=$(pactl get-default-source 2>/dev/null)
src_desc=$(pactl list sources 2>/dev/null \
  | awk -v n="$src_name" '
      /^Source #/ {d=""; m=0}
      /^\tName: / {m=($2==n)}
      /^\tDescription: / {sub(/^\tDescription: /,""); d=$0; if (m) {print d; exit}}
    ')
[ -n "$src_desc" ] || src_desc="$src_name"

MIC=$(printf '\uf130')        # nf-fa-microphone
MIC_OFF=$(printf '\uf131')    # nf-fa-microphone_slash

# dedupe the app list for the tooltip
mapfile -t uniq < <(printf '%s\n' "${apps[@]}" | sort -u)

tt="$(hdr Microphone)${nl}${nl}"
if (( muted )); then
  tt+="$(row State 'MUTED — they cannot hear you')${nl}"
else
  tt+="$(row State 'live')${nl}"
  tt+="$(row Level "${vol}%")${nl}"
fi
tt+="$(row Device "$src_desc")${nl}"
tt+="${nl}$(sect 'Recording now')${nl}"
for a in "${uniq[@]}"; do tt+="$(row '·' "$a")${nl}"; done
tt+="${nl}$(dim 'click to toggle mute')"

if (( muted )); then
  emit "${MIC_OFF}" "$tt" "muted"
else
  emit "${MIC}" "$tt" "live"
fi
