#!/usr/bin/env bash
# Content shown INSIDE the media capsule while it is hovered
# (revealed child of group/media). The non-hover leader stays as the
# player name (mpris {player}). Read-only, plain text; empty when nothing
# is playing so the child collapses.
set -uo pipefail

meta=$(playerctl metadata --format '{{title}} — {{artist}}' 2>/dev/null) || exit 0
[ -n "$meta" ] || exit 0
printf '%s\n' "$meta"
