#!/usr/bin/env python3
"""Month calendar for the centre module's tooltip — a stand-in for Waybar's
native `{calendar}` (the clock module is replaced by `custom/phrase`).

    phrase-calendar.py [month-offset]

Matches the previous look: `<tt>`-wrapped, Sunday-first, ISO week numbers
(of each row's Monday) on the right, today bold-underlined white (only when viewing the current
month, i.e. offset 0).
"""
import calendar
import datetime
import sys

HEADER = "Su Mo Tu We Th Fr Sa"

off = int(sys.argv[1]) if len(sys.argv) > 1 else 0
today = datetime.date.today()
year, month = today.year, today.month + off
year += (month - 1) // 12
month = (month - 1) % 12 + 1

cal = calendar.Calendar(firstweekday=6)  # Sunday
rows = [HEADER]
for week in cal.monthdatescalendar(year, month):
    cells = []
    for d in week:
        if d.month != month:
            cells.append("  ")
        elif d == today and off == 0:
            cells.append(f"<span color='#ffffff'><b><u>{d.day:2d}</u></b></span>")
        else:
            cells.append(f"{d.day:2d}")
    wk = week[1].isocalendar()[1]
    rows.append(" ".join(cells) + f"  {wk:2d}")

title = f"{calendar.month_name[month]} {year}".center(len(HEADER))
print("<tt>" + title + "\n" + "\n".join(rows) + "</tt>")
