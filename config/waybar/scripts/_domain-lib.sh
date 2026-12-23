# Shared helpers for the Waybar domain-pill scripts.
# Sourced, not executed. Keeps every domain tooltip on one visual grammar:
#
#   <b>Title</b>
#   <dim>context line</dim>          (optional)
#
#   Key          value
#   Key          value
#
#   <dim>Section</dim>              (optional group header)
#   Key          value
#
# All tooltips render through the global monospaced `tooltip` CSS, so column
# alignment is done here with fixed-width printf.

DIM='#8b8b8b'          # secondary text
OK='#e5e7eb'           # bright value
KW=9                   # key column width

# Ring indicators (ring.sh, 2026-12-09). Kept here because this file is themed:
# Settings > Looks recolours these literals with the rest of the bar.
RING_FG='#e5e7eb'      # arc, healthy
RING_TRACK='#4a4a4a'   # the unfilled part of the circle
RING_WARN='#f5a623'    # arc, attention (amber, as the bar's .warning)
RING_CRIT='#ef4444'    # arc, problem (red, as the bar's .critical)
RING_MUTED='#8b8b8b'   # arc + glyph when muted / paused / stale
RING_WORK='#f7768e'    # Pomodoro phases, same as #custom-pomodoro.work/.short/.long
RING_SHORT='#9ece6a'
RING_LONG='#7dcfff'
RING_SYS='#8cc8ff'     # system rings (RAM / fan / temp) at rest: "this is the machine" blue
RING_CLAUDE='#d97757'  # the AI ring: Claude's terracotta

# SEVERITY THRESHOLDS (2026-12-09): ONE table for the rings (ring.sh) and their numbers
# (sysinfo.sh), so the arc, the glyph inside it and the number change colour together.
#   "<warning at> <critical at>"
SEV_RAM="80 90"; SEV_FAN="80 95"; SEV_TEMP="75 85"; SEV_AI="60 85"
# sev_class <value> <warn> <crit> -> normal | warning | critical
sev_class() {
  if   (( $1 >= $3 )); then printf critical
  elif (( $1 >= $2 )); then printf warning
  else                      printf normal; fi
}

nl=$'\n'

dim()  { printf '<span color="%s">%s</span>' "$DIM" "$1"; }
hdr()  { printf '<b>%s</b>' "$1"; }
sect() { printf '<span color="%s">%s</span>' "$DIM" "$1"; }

# row <key> <value...>   -> "Key          value"
row()  { printf "%-${KW}s %s" "$1" "$2"; }

# RING TOOLTIPS (2026-12-10): a ring (an `image` module, ring.sh) and the number beside it are
# two hover targets, and the ring only had a one-line tooltip, so the tooltip changed while the
# pointer crossed one item. The number's script saves its card with tip_save; ring.sh shows it
# with tip_load. An image module reads ONE tooltip line, so newlines travel as &#10; (Pango
# markup turns it back into a line break).
TIP_DIR="${RING_DIR:-${XDG_RUNTIME_DIR:-/tmp}/waybar-rings}"
tip_save() {   # tip_save <name> <tooltip markup>
  mkdir -p "$TIP_DIR" 2>/dev/null
  local tmp="$TIP_DIR/.$1.$$.tip"
  local br='&#10;'      # quoted: bash 5.2 reads a bare & in ${//} as "the match"
  printf '%s' "${2//$'\n'/"$br"}" >"$tmp" 2>/dev/null && mv -f "$tmp" "$TIP_DIR/$1.tip"
}
tip_load() {   # tip_load <name> <fallback line>  -> one line
  local f="$TIP_DIR/$1.tip"
  if [ -s "$f" ]; then cat "$f"; echo; else printf '%s\n' "$2"; fi
}

# emit <text> <tooltip> <class>   -> Waybar JSON
emit() {
  jq -cn --arg t "$1" --arg tt "$2" --arg c "${3:-}" \
    '{text: $t, tooltip: $tt, class: $c}'
}
