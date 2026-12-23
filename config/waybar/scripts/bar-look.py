#!/usr/bin/env python3
"""Waybar look engine (2026-12-09): look, size and what shows, as DATA.

Settings > Waybar (controlpanel) and you drive it; it writes two generated files and
restarts the bar:

  ~/.config/waybar/look.jsonc  pulled in by config.jsonc's "include". Waybar merges an included
                               file key by key (recursively) and the main file wins, so this holds
                               ONLY what the look decides: height, the zone lists, each half's
                               members (filtered by what is shown), the ring image sizes.
  ~/.config/waybar/look.css    @import-ed at the top of style.css. GEOMETRY (font size,
                               margins, paddings, radii, the pill's fixed outer spacers) and the
                               Contrast factors (alpha / shade / mix of style.css's named colours
                               and currentColor): no colour literal, so the theme engine never
                               needs to know about it.
                               Every selector starts with `window#waybar`, which outranks the
                               matching rule in style.css, so these values always win.

Colours stay in the themed style.css, one block per look.

Why per-look GROUP IDs and not a window class: Waybar's only window-class hook is the config's
"name", and that also becomes the layer-shell NAMESPACE (bar.cpp) -- the Hyprland blur rule and
the auto-hide daemon both look for the namespace "waybar". So each look uses its own group ids
(pill: island-l/c/r, islands: isl-l/c/r, classic: bar-l/c/r) and style.css scopes by those.

Usage:
  bar-look.py get KEY              look | size | height | font_px | icon_px | spacing |
                                   pill_width | window_gap | font_family (mono|sans) | font_weight
                                   (regular|medium|semibold|bold) | soft_units | clock_emphasis |
                                   faded_text | pill_solidity | pill_lightness | ring_track (%) |
                                   pill_edge (off|faint|visible|strong) | show.<item>
  bar-look.py set KEY VALUE        writes the state, regenerates, restarts the bar (debounced)
  bar-look.py apply [--no-restart] regenerate from the state
  bar-look.py status               the state as JSON

State: ~/.local/state/waybar-look/state.json. Env overrides (tests): WAYBAR_LOOK_STATE,
WAYBAR_LOOK_DIR (where look.jsonc / look.css go), WAYBAR_LOOK_NO_RESTART=1, WAYBAR_LOOK_MONW.
"""
from __future__ import annotations

import functools
import json
import os
import subprocess
import sys
import time

HOME = os.path.expanduser("~")
STATE = os.environ.get("WAYBAR_LOOK_STATE",
                       os.path.join(HOME, ".local/state/waybar-look/state.json"))
OUTDIR = os.environ.get("WAYBAR_LOOK_DIR", os.path.join(HOME, ".config/waybar"))
RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
TOKEN = os.path.join(RUNTIME, "waybar-look.token")
LOCK = os.path.join(RUNTIME, "cp-waybar-restart.lock")   # the theme engine's lock: serialised

LOOKS = ("pill", "islands", "classic")
PRESETS = {  # height, font_px, icon_px, spacing
    "small":  {"height": 38, "font_px": 13, "icon_px": 20, "spacing": 12},
    "medium": {"height": 46, "font_px": 14, "icon_px": 24, "spacing": 20},
    "large":  {"height": 54, "font_px": 15, "icon_px": 28, "spacing": 26},
}
LIMITS = {"height": (30, 72), "font_px": (10, 20), "icon_px": (14, 36),
          "spacing": (4, 48), "pill_width": (0, 3840), "window_gap": (0, 20),
          # CONTRAST (2026-12-10, Settings > Waybar > Contrast), all in %:
          "faded_text": (30, 100),     # units, date, other workspaces, paused / off items
          "pill_solidity": (0, 100),   # 0 = the theme's see-through ground, 100 = opaque
          "pill_lightness": (0, 100),  # shade() of the ground: lifts it off dark wallpapers
          "ring_track": (0, 50)}       # the unfilled ring, lifted toward the glyph colour
# Pill edge: a multiple of the theme's @wb_hairline (faint = the theme's own)
EDGES = {"off": 0, "faint": 1, "visible": 2, "strong": 3}
ITEMS = ("workspaces", "media", "ai", "pomodoro", "ram", "fan", "temp",
         "brightness", "wifi", "bluetooth", "volume", "alerts", "quicksettings")
# TYPOGRAPHY (2026-12-09): family, weight, soft units, clock emphasis. Default = "A" (Medium +
# soft units + clock emphasis), chosen from a rendered side-by-side preview.
FAMILIES = {"mono": '"JetBrainsMono Nerd Font"',
            "sans": '"Adwaita Sans", "JetBrainsMono Nerd Font"'}     # icons fall back to the NF
WEIGHTS = {"regular": 400, "medium": 500, "semibold": 600, "bold": 700}
BOOLS = ("soft_units", "clock_emphasis")
DEFAULT = {"look": "pill", "size": "medium", **PRESETS["medium"], "pill_width": 0,
           "window_gap": 0,      # px of layer margin on the WINDOW side (2026-12-10), see config()
           "font_family": "mono", "font_weight": "medium", "soft_units": True,
           "clock_emphasis": True,
           # contrast: 55 / 0 / 0 / faint / 0 is the look before 2026-12-10 (it read as dim)
           "faded_text": 75, "pill_solidity": 50, "pill_lightness": 30, "pill_edge": "visible",
           "ring_track": 20,
           "show": {k: True for k in ITEMS}}

GROUP_IDS = {"pill": ("island-l", "island-c", "island-r"),
             "islands": ("isl-l", "isl-c", "isl-r"),
             "classic": ("bar-l", "bar-c", "bar-r")}


# -- state -----------------------------------------------------------------------------------
def load() -> dict:
    st = json.loads(json.dumps(DEFAULT))
    try:
        with open(STATE, encoding="utf-8") as fh:
            got = json.load(fh)
        for k, v in got.items():
            if k == "show" and isinstance(v, dict):
                st["show"].update({i: bool(b) for i, b in v.items() if i in ITEMS})
            elif k in st:
                st[k] = v
    except (OSError, ValueError):
        pass
    if st["look"] not in LOOKS:
        st["look"] = "pill"
    if st["font_family"] not in FAMILIES:
        st["font_family"] = DEFAULT["font_family"]
    if st["font_weight"] not in WEIGHTS:
        st["font_weight"] = DEFAULT["font_weight"]
    if not isinstance(st["pill_edge"], str) or st["pill_edge"] not in EDGES:
        st["pill_edge"] = DEFAULT["pill_edge"]
    for k in BOOLS:
        st[k] = bool(st[k])
    for k, (lo, hi) in LIMITS.items():
        try:
            st[k] = max(lo, min(hi, int(round(float(st[k])))))
        except (TypeError, ValueError):
            st[k] = DEFAULT[k]
    return st


def save(st: dict):
    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    _write(STATE, json.dumps(st, indent=1) + "\n")


def _write(path: str, text: str):
    tmp = f"{path}.{os.getpid()}.tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.replace(tmp, path)


def size_name(st: dict) -> str:
    for name, p in PRESETS.items():
        if all(st[k] == v for k, v in p.items()):
            return name
    return "custom"


# -- what goes where -------------------------------------------------------------------------
def members(st: dict) -> dict:
    s = st["show"]
    system = []
    for k in ("ram", "fan", "temp"):
        if s[k]:
            system += [f"image#ring-{k}", f"custom/{k}"]
    # brightness = TWO modules shown as one item (2026-12-10): custom/nightlight draws the icon
    # (the brightness glyph, or a moon while night light is on) and backlight the number after it
    controls = [m for k, m in (("brightness", "custom/nightlight"), ("brightness", "backlight"),
                               ("wifi", "network"), ("bluetooth", "custom/bt"),
                               ("volume", "custom/audio")) if s[k]]
    # 2026-12-09 regroup: left = workspaces · media · AI · Pomodoro;
    # right = system rings · controls (+ the mic / screen-share alerts)
    left = (["hyprland/workspaces"] if s["workspaces"] else []) \
        + (["group/media"] if s["media"] else []) + (["group/ai"] if s["ai"] else []) \
        + (["group/pomo"] if s["pomodoro"] else [])
    right = (["group/system"] if system else []) + (["group/controls"] if controls else []) \
        + (["privacy", "custom/mic"] if s["alerts"] else []) \
        + (["custom/qs"] if s["quicksettings"] else [])     # the Arch logo: always last
    return {"left": left, "right": right, "system": system, "controls": controls}


# -- geometry ---------------------------------------------------------------------------------
def geom(st: dict) -> dict:
    H, F, I, SP = st["height"], st["font_px"], st["icon_px"], st["spacing"]
    look = st["look"]
    sv = 2                                                        # hover-pill inset in a section
    if look == "classic":
        sv = max(3, round(H * 0.11))                              # capsules inset in the strip
    # the tallest thing in a section: a ring, or a label with a 130 % icon (~1.35 line height)
    content = max(I, int(F * 1.3 * 1.35 + 0.99)) + 2 * sv + 2
    if look == "pill":
        # the pill pieces' 1 px top + bottom hairline, plus 1 px: rows mixing raised 130 % icons
        # and plain labels are baseline-aligned, which made Waybar need 34 px at 45/14
        # ("Requested height 33 is less than the minimum height 34", 2026-12-09)
        content += 3
    m = 0 if look == "classic" else max(2, min(round(H * 0.13), (H - content) // 2))
    h = H - 2 * m                                                 # island height
    I = max(12, min(I, h - 2 * sv - 2))                           # a ring must fit
    return {"H": H, "F": F, "I": I, "SP": SP, "m": m, "h": h, "sv": sv,
            "half": SP // 2, "ig": max(4, SP // 2), "rn": max(3, round(SP / 5)),
            "cp": max(6, round(SP * 0.9)), "wsp": max(4, round(F * 0.45)),
            "r": h // 2}


CAL_HALF = 0        # px added to the estimate if the live bar disagrees; checked 2026-12-09 (Medium, bold): the right half fills M exactly (last text 13 px = padding from the end)


def estimate_halves(st: dict, g: dict) -> tuple:
    """(left, right): each pill half's content width AT REST (default state -- 3 workspaces, NO
    player, the Pomodoro at its fixed width). Since 2026-12-10 only the RIGHT half gets its width
    as a CSS min-width (M); the left half hugs its content, so no gap collects beside the clock
    (the pill then reaches further right than left). Calibrated against pixel measurements of the
    real bar."""
    cw = g["F"] * 0.6                       # JetBrains Mono advance (Adwaita digits are ~tabular)
    ic = cw * 1.3 + cw                      # a 130 % icon + its space
    num = lambda n: g["I"] + g["rn"] + n * cw          # ring + number of n chars
    mm = members(st)
    s = st["show"]
    left = 0.0
    if s["workspaces"]:
        left += 3 * (2 * g["wsp"] + cw) + 8 + g["ig"]
    if s["ai"]:
        left += g["ig"] + num(3)
    if s["pomodoro"]:
        left += g["ig"] + num(6)
    right = 0.0
    k = len(mm["system"]) // 2
    if k:
        right += 8 + k * num(3) + (k - 1) * g["ig"]
    # the brightness item is two modules (icon = custom/nightlight, number = backlight) but ONE
    # item: count it once, or the estimate gains a phantom gap (+10 px, 2026-12-10)
    widths = {"backlight": ic + 3 * cw, "custom/nightlight": 0, "network": ic + 3 * cw,
              "custom/bt": ic + 3 * cw, "custom/audio": ic + 3 * cw}
    items = [widths[c] for c in mm["controls"] if widths[c]]
    if items:                                    # one tight group, items ig apart
        right += g["SP"] + sum(items) + (len(items) - 1) * g["ig"] + 8
    if s["quicksettings"]:                       # the Arch-logo capsule (qs_geom)
        right += g["ig"] + qs_geom(st, g)["w"]
    # the mic / screen-share alerts are NOT reserved: they are rare and brief
    return int(left + CAL_HALF), int(right + CAL_HALF)


def estimate_half(st: dict, g: dict) -> int:
    """The wider half's at-rest estimate. Since 2026-12-10 (evening) neither half gets it as a
    min-width unless a Pill width is set: each half hugs its own content (pill_left_half /
    pill_right_half)."""
    return max(estimate_halves(st, g))


QS_GLYPH = "\uf303"                     # nf-linux-archlinux


@functools.lru_cache(maxsize=16)
def _qs_ink_cached(fam: str, wt: int, fs: int):
    return _qs_ink_measure(fam, wt, fs)


def _qs_ink(st: dict, fs: int):
    """Cached per (family, weight, size): css() and estimate_half() both ask, and the Settings
    preview asks on every redraw."""
    return _qs_ink_cached(FAMILIES[st["font_family"]].replace('"', ""),
                          WEIGHTS[st["font_weight"]], fs)


def _qs_ink_measure(fam: str, wt: int, fs: int):
    """(ink left, ink right, cell width) of the Arch glyph in px, relative to its cell's left edge,
    rasterised with Pango like icon_table(). The Nerd Font glyph is ~16 px of ink in a 10 px cell
    and starts at the cell's left, so a symmetric padding left it ~2.5 px right of its capsule's
    centre (measured on the bar, 2026-12-09). None without Pango/cairo."""
    try:
        import gi
        gi.require_version("Pango", "1.0")
        gi.require_version("PangoCairo", "1.0")
        import cairo
        from gi.repository import Pango, PangoCairo
        x0, x1, _y0, _y1 = _ink(QS_GLYPH, fam, wt, fs)          # drawn at x = 20
        lay = PangoCairo.create_layout(cairo.Context(cairo.ImageSurface(cairo.FORMAT_A8, 4, 4)))
        fd = Pango.FontDescription()
        fd.set_family(fam)
        fd.set_weight(wt)
        fd.set_absolute_size(fs * Pango.SCALE)
        lay.set_font_description(fd)
        lay.set_text(QS_GLYPH, -1)
        return x0 - 20, x1 - 20 + 1, lay.get_pixel_extents()[1].width
    except Exception:                    # noqa: BLE001
        return None


def qs_geom(st: dict, g: dict) -> dict:
    """The Quick Settings capsule: the Arch glyph a little larger than the text (fs) on a faint
    round capsule like #media. Its ink is centred, not its cell: pl / pr are the left / right
    paddings that put the measured ink in the middle, and the capsule is at least as wide as it
    is tall (a circle at rest). w = its width for estimate_half()."""
    fs = round(g["F"] * 1.15)
    hc = g["h"] - 2 * (g["sv"] + 2)                     # capsule height (its margins: sv + 2)
    m = _qs_ink(st, fs)
    if m is None:                                       # no Pango: the old symmetric padding
        pad = max(8, round(g["F"] * 0.75))
        return {"fs": fs, "pl": pad, "pr": pad, "w": 2 * pad + round(fs * 0.9), "r": hc // 2}
    ix0, ix1, cell = m
    total = max(hc, (ix1 - ix0) + 2 * max(6, round(g["F"] * 0.45)))
    # capsule [0, pl + cell + pr]; the ink's centre is pl + (ix0 + ix1) / 2: make it total / 2
    pl = round(total / 2 - (ix0 + ix1) / 2)
    pr = total - cell - pl
    return {"fs": fs, "pl": max(0, pl), "pr": max(0, pr), "w": total, "r": max(6, hc // 2)}


def monitor_width() -> int:
    if os.environ.get("WAYBAR_LOOK_MONW"):
        return int(os.environ["WAYBAR_LOOK_MONW"])
    try:
        mons = json.loads(subprocess.run(["hyprctl", "monitors", "-j"], capture_output=True,
                                         text=True, timeout=3).stdout)
        return int(min(m["width"] / (m.get("scale") or 1) for m in mons))
    except Exception:                       # noqa: BLE001  (no Hyprland: a sane default)
        return 1920


def pill_half(st: dict, g: dict) -> int:
    """M: both halves' min-width when the Pill width setting > 0 fixes the at-rest width (the
    pill balanced). With Pill width 0 (fit content) only the estimate; no half uses it."""
    if st["pill_width"]:
        return max(0, int((st["pill_width"] - clock_width(g)) / 2))
    return estimate_half(st, g)


def pill_left_half(st: dict, g: dict) -> int:
    """The left half's at-rest width: M when the Pill width setting fixes it, else its own content
    estimate -- it hugs its content (2026-12-10), so no gap collects beside the clock.
    (Mirroring both halves was tried and reverted the same day: the user prefers the Pomodoro ->
    clock gap matching clock -> system over a symmetric outline.)"""
    if st["pill_width"]:
        return pill_half(st, g)
    return estimate_halves(st, g)[0]


def pill_right_half(st: dict, g: dict) -> int:
    """The right half's at-rest width (without clock_gap_r): M when the Pill width setting fixes
    it, else its own content estimate. It hugs its content like the left half (2026-12-10,
    evening): a min-width of M left empty pill after the Arch logo whenever the right content
    was narrower than the estimate (no headset battery: 26 px), and when the left estimate was
    the wider one, the left side's content set the right side's width. Now each half is sized
    by its own content only, and the logo always ends the pill."""
    if st["pill_width"]:
        return pill_half(st, g)
    return estimate_halves(st, g)[1]


def clock_even(g: dict) -> int:
    """The clock label's content min-width: just above its natural 17-character width, EVEN."""
    import math
    w = math.ceil(17 * g["F"] * 0.6) + 3
    return w + (w % 2)


def clock_gap_r(g: dict) -> int:
    """Extra px between the clock and the right half (2026-12-10), so clock -> RAM ring matches
    Pomodoro -> clock. The Pomodoro label is min-length 6, left-aligned, and "mm:ss" is 5
    characters: one empty character slot (F * 0.6 px) sits before the clock that the right half
    doesn't have. Measured at Medium: 42 px left vs 33 px right, ink to ink; round(8.4) = 8
    gives 42 / 42 (9 gave 43). "mm:ss" matches -- running with the countdown, or paused (the
    frozen time since 2026-12-10; "PAUSED" filled the slot, 35 px); "WORK" leaves two (~51 px). The padding adds to the half's min-width, so the pill and the
    logo move right by this much (qs_zone() includes it)."""
    return round(g["F"] * 0.6)


def clock_width(g: dict) -> int:
    return int(17 * g["F"] * 0.6 + 2 * g["cp"])


# -- outputs -----------------------------------------------------------------------------------
WAYBAR_CONFIG = os.path.join(OUTDIR, "config.jsonc")


def bar_position() -> str:
    """"top" / "bottom": the edge Waybar is on. config.jsonc IS that state (bar-position.sh
    rewrites the one key and runs `apply` before restarting); the same regex as
    hypr/panels/_panel.py bar_position(). Unreadable -> "bottom", where the bar lives."""
    import re
    try:
        with open(WAYBAR_CONFIG, encoding="utf-8") as fh:
            m = re.search(r'"position"\s*:\s*"(top|bottom)"', fh.read())
        return m.group(1) if m else "bottom"
    except OSError:
        return "bottom"


def config(st: dict, g: dict) -> dict:
    L, C, R = GROUP_IDS[st["look"]]
    mm = members(st)
    margin = {"margin-left": 0, "margin-right": 0, "margin-top": 0, "margin-bottom": 0}
    extra = {}
    if st["look"] == "pill":
        # ANCHORED ON THE CLOCK (2026-12-09): a full-width TRANSPARENT window; the pill is painted
        # on three touching pieces (island-l | island-c | island-r). The clock is modules-center,
        # so it is always the screen's exact centre; transparent expanding spacers push the halves
        # against it. The right half has min-width M (css); the left half hugs its content
        # (2026-12-10, no gap beside the clock), so each half grows OUTWARD alone. (The earlier
        # content-sized window -- "width": 2 -- did not regrow once mapped, and GTK then pushed
        # the clock off centre.)
        left, right = ["custom/spacer-l", f"group/{L}"], [f"group/{R}", "custom/spacer-r"]
        margin = {"margin-left": 0, "margin-right": 0, "margin-top": g["m"],
                  "margin-bottom": g["m"]}
        height = g["h"]
    elif st["look"] == "islands":
        left, right = [f"group/{L}", "custom/spacer-l"], ["custom/spacer-r", f"group/{R}"]
        height = g["H"]
    else:
        left, right = [f"group/{L}", "image#strip-l"], ["image#strip-r", f"group/{R}"]
        height = g["H"]
    # WINDOW GAP (2026-12-10): the two layer margins are no longer equal. The OUTER one (screen
    # edge) keeps the look's float; the INNER one (window side) is Settings > Waybar > Gap to
    # windows. Waybar reserves height + both margins, and Hyprland adds gaps_out, so windows sit
    # gaps_out + window_gap from the pill (5 px at the default 0; it was 10 with inner = m).
    # Readers of "how far the bar reaches" use height + the OUTER margin (_panel.bar_height,
    # autohide.sh).
    inner = "margin-top" if bar_position() == "bottom" else "margin-bottom"
    margin[inner] = st["window_gap"]
    out = {"height": height, **margin, "modules-left": left,
           "modules-center": [f"group/{C}"], "modules-right": right,
           f"group/{L}": {"modules": mm["left"]}, f"group/{C}": {"modules": ["custom/phrase"]},
           f"group/{R}": {"modules": mm["right"]},
           "group/system": {"modules": mm["system"]},
           "group/controls": {"modules": mm["controls"]},
           "custom/spacer-l": {"expand": st["look"] in ("islands", "pill")},
           "custom/spacer-r": {"expand": st["look"] in ("islands", "pill")}, **extra}
    for ring in ("ai", "ram", "fan", "temp", "pomo"):
        out[f"image#ring-{ring}"] = {"size": g["I"]}
    # backlight is a native module: its unit markup lives here (config.jsonc has no "format")
    tbl = icon_table(st, g)
    # no icon: custom/nightlight, right before it, draws it (nightlight.sh via wb_icon)
    out["backlight"] = {"format": "{percent}" + unit_markup(st, "%")}
    # Wi-Fi: strength icon + signal % (2026-12-09); ethernet / offline stay icon-only
    out["network"] = {"format-wifi": "{icon}{signalStrength}" + unit_markup(st, "%"),
                      "format-icons": [icon(tbl, x) for x in ICONS["wifi"]],
                      "format-ethernet": icon_end(tbl, ICONS["wired"][0]),
                      "format-disconnected": icon_end(tbl, ICONS["wifioff"][0])}
    return out


# -- control icons: measured alignment ------------------------------------------------------------
# Every control icon is a Nerd Font glyph at 130 %. Enlarged, it grows up from the baseline (so
# it sat higher than the digits) and its ink is narrower/wider than its advance (so the gap to
# the number ran 4-14 px). icon_table() renders each glyph with Pango in the bar's own family /
# weight / size and returns markup with a `rise` that centres its ink on the digits' ink and a
# `letter_spacing` that leaves the same gap after its ink. Measured units (2026-12-09, by pixels):
# rise 1024 = 1 px up; letter_spacing 2048 = 1 px more gap after a span-final glyph.
ICONS = {"bright": ["\U000f00de", "\U000f00df", "\U000f00e0"],
         "wifi": ["\U000f091f", "\U000f0922", "\U000f0925", "\U000f0928"],
         "wired": ["\U000f0200"], "wifioff": ["\U000f092e"],
         "bt": ["\U000f00af", "\U000f00b1", "\U000f00b2"],
         "vol": ["\U000f057e", "\U000f0580", "\U000f057f", "\U000f0581"],
         "night": ["\U000f0594"]}            # the brightness icon while night light is on


def _ink(markup: str, fam: str, weight: int, px: int):
    import cairo
    from gi.repository import Pango, PangoCairo
    surf = cairo.ImageSurface(cairo.FORMAT_A8, 4 * px + 80, 4 * px + 40)
    cr = cairo.Context(surf)
    lay = PangoCairo.create_layout(cr)
    fd = Pango.FontDescription()
    fd.set_family(fam)
    fd.set_weight(weight)
    fd.set_absolute_size(px * Pango.SCALE)
    lay.set_font_description(fd)
    lay.set_markup(markup, -1)
    cr.move_to(20, 20)
    PangoCairo.show_layout(cr, lay)
    surf.flush()
    d, st, w, h = surf.get_data(), surf.get_stride(), surf.get_width(), surf.get_height()
    xs, ys = [], []
    for y in range(h):
        row = d[y * st:y * st + w]
        for x in range(w):
            if row[x] > 60:
                xs.append(x)
                ys.append(y)
    return min(xs), max(xs), min(ys), max(ys)


def icon_table(st: dict, g: dict) -> dict:
    """glyph -> markup ("<span size='130%' rise=.. letter_spacing=..>G</span>"); {} if Pango or
    cairo is unavailable (callers then fall back to a plain 130 % span)."""
    try:
        import gi
        gi.require_version("Pango", "1.0")
        gi.require_version("PangoCairo", "1.0")
        fam = FAMILIES[st["font_family"]].replace('"', "")
        wt, px = WEIGHTS[st["font_weight"]], g["F"]
        gap = max(3, round(px * 0.36))                   # ink -> number, 5 px at 14 px
        out = {}
        for glyphs in ICONS.values():
            for gl in glyphs:
                ic = _ink(f"<span size='130%'>{gl}</span><span alpha='1'>0</span>", fam, wt, px)
                z = _ink(f"<span size='130%' alpha='1'>{gl}</span>0", fam, wt, px)
                rise = round(((ic[2] + ic[3]) / 2 - (z[2] + z[3]) / 2) * 1024)   # + = up
                ls = round((gap - (z[0] - ic[1] - 1)) * 2048)
                out[gl] = f"<span size='130%' rise='{rise}' letter_spacing='{ls}'>{gl}</span>"
        # the night-light moon stands in for the brightness glyph (nightlight.sh): give it the
        # sun's exact advance (the difference goes after it, as gap) so the items after it don't
        # move when night light toggles (the moon is ~3 px narrower; 2026-12-10)
        num_x = lambda mk: _ink(f"<span alpha='1'>{mk}</span>0", fam, wt, px)[0]   # noqa: E731
        ref = num_x(out[ICONS["bright"][0]])
        for gl in ICONS["night"]:
            d = ref - num_x(out[gl])                       # px the moon is narrower
            if d:
                mk = out[gl]
                ls_old = int(mk.split("letter_spacing='")[1].split("'")[0])
                out[gl] = mk.replace(f"letter_spacing='{ls_old}'",
                                     f"letter_spacing='{ls_old + d * 2048}'")
        return out
    except Exception:                    # noqa: BLE001  (no gi/cairo: today's markup)
        return {}


def icon(tbl: dict, gl: str) -> str:
    return tbl.get(gl, f"<span size='130%'>{gl}</span> ")


# An icon with nothing after it (Wi-Fi, Bluetooth on/off): Pango applies letter_spacing only
# BETWEEN characters, so a lone glyph kept its 11 px cell and GTK clipped its 18 px of ink. A
# near-zero-size trailing space makes the spacing (and so the full ink + gap) count.
LONE_END = "<span size='1'> </span>"


def icon_end(tbl: dict, gl: str) -> str:
    return icon(tbl, gl) + LONE_END if gl in tbl else icon(tbl, gl)


# -- typography ---------------------------------------------------------------------------------
def fade(st: dict, off: int = 0) -> int:
    """Faded text, in %: units and paused / off items = faded_text, the date 5 brighter, the other
    workspaces 10 dimmer. faded_text 55 is the look before 2026-12-10 (units 55, date 60, workspaces
    #6b6b6b = 46 % of the bar's #e6e6e6)."""
    return max(10, min(100, st["faded_text"] + off))


def ground(st: dict) -> str:
    """The pill / island ground from the theme's @wb_ground: lighter (shade) and more opaque (mix
    toward itself at full alpha; GTK3 clamps alpha() at 1). No colour literal."""
    g = "@wb_ground"
    if st["pill_lightness"]:
        g = f"shade({g}, {1 + st['pill_lightness'] / 100:.2f})"
    if st["pill_solidity"]:
        g = f"mix({g}, alpha({g}, 100), {st['pill_solidity'] / 100:.2f})"
    return g


def edge(st: dict) -> str:
    k = EDGES[st["pill_edge"]]
    return "transparent" if k == 0 else "@wb_hairline" if k == 1 else f"alpha(@wb_hairline, {k})"


def unit_markup(st: dict, u: str) -> str:
    """Soft units: the %, °C after a number fainter, same size (alpha, no colour literal, so the
    theme engine never sees it)."""
    return f"<span alpha='{fade(st)}%'>{u}</span>" if st["soft_units"] else u


def wb_icon_fn(st: dict) -> str:
    """wb_icon <glyph>: the measured markup for a control icon (bt.sh, audio-domain.sh)."""
    tbl = icon_table(st, geom(st))
    lines = ["wb_icon() {", '  case "$1" in']
    for gl, mk in tbl.items():
        lines.append(f"    {gl}) printf '%s' {json.dumps(mk, ensure_ascii=False)} ;;")
    lines += ["    *) printf \"<span size='130%%'>%s</span> \" \"$1\" ;;", "  esac", "}"]
    return "\n".join(lines) + "\n"


def env(st: dict) -> str:
    """look.env, sourced by the bar's scripts (sysinfo, ai-usage, audio-domain, bt, phrase):
    the markup for units and for the clock's date / time."""
    w = WEIGHTS[st["font_weight"]]
    u_open, u_close = (f"<span alpha='{fade(st)}%'>", "</span>") if st["soft_units"] else ("", "")
    if st["clock_emphasis"]:
        d_open, d_close = f"<span alpha='{fade(st, 5)}%'>", "</span>"
        t_open, t_close = f"<span weight='{min(800, max(600, w + 100))}'>", "</span>"
    else:
        d_open = d_close = t_open = t_close = ""
    q = lambda v: "'" + v.replace("'", "'\\''") + "'"
    return ("# GENERATED by waybar/scripts/bar-look.py (Settings > Waybar > Text). Sourced by the\n"
            "# bar scripts; edits here are overwritten.\n"
            f"WB_U_OPEN={q(u_open)}; WB_U_CLOSE={q(u_close)}\n"
            f"WB_DATE_OPEN={q(d_open)}; WB_DATE_CLOSE={q(d_close)}\n"
            f"WB_TIME_OPEN={q(t_open)}; WB_TIME_CLOSE={q(t_close)}\n"
            # ring.sh: opacity of the glyph-coloured circle laid over the dim ring track
            f"WB_TRACK_LIFT={st['ring_track'] / 100:.2f}\n"
            'wb_unit() { printf \'%s%s%s\' "$WB_U_OPEN" "$1" "$WB_U_CLOSE"; }\n'
            + wb_icon_fn(st))


def css(st: dict, g: dict) -> str:
    look = st["look"]
    L, C, R = GROUP_IDS[look]
    W = "window#waybar"
    sec = ", ".join(f"{W} {s}" for s in ("#workspaces", "#ai", "#system", "#controls"))
    QG = qs_geom(st, g)
    out = [f"/* GENERATED by waybar/scripts/bar-look.py -- edit Settings > Waybar, not this file.\n"
           f"   look={look} size={size_name(st)} height={g['H']} font={g['F']} icon={g['I']}"
           f" spacing={g['SP']} -- geometry + contrast factors; no colour literals (those are in style.css). */",
           f"{W} * {{ font-size: {g['F']}px; font-family: {FAMILIES[st['font_family']]};"
           f" font-weight: {WEIGHTS[st['font_weight']]};"
           + (' font-feature-settings: "tnum";' if st["font_family"] == "sans" else "") + " }",
           f"{W} #workspaces button {{ font-size: {g['F']}px; padding: 0 {g['wsp']}px;"
           f" font-family: {FAMILIES[st['font_family']]}; font-weight: {WEIGHTS[st['font_weight']]};"
           f" margin: 2px 0; border-radius: {max(6, g['h'] // 2 - 4)}px; }}",
           # sections: SP apart
           f"{sec} {{ margin: {g['sv']}px {g['half']}px; padding: 0;"
           f" border-radius: {max(6, g['r'] - 3)}px; }}",
           f"{W} #media, {W} #pomo {{ margin: {g['sv']}px 0; padding: 0;"
           f" border-radius: {max(6, g['r'] - 3)}px; }}",
           f"{W} #custom-phrase {{ margin: {g['sv']}px 0; padding: 0 {g['cp']}px;"
           f" border-radius: {max(6, g['r'] - 3)}px; }}",
           # items: ring + number, icon + number
           f"{W} #system > widget > #image {{ padding-left: {g['ig']}px; }}",
           f"{W} #system > widget:first-child > #image {{ padding-left: 0; }}",
           f"{W} #system > widget > box, {W} #ai > widget > box {{ padding-left: {g['rn']}px; }}",
           f"{W} #controls > widget > box,"
           f" {W} #controls > widget > #network {{ padding: 0 0 0 {g['ig']}px; }}",
           f"{W} #controls > widget:first-child > box,"
           # backlight is the number of the brightness item: glued to its icon (nightlight)
           f" {W} #controls > widget > #backlight {{ padding-left: 0; }}",
           f"{W} #pomo > widget > #image {{ margin-left: {g['half']}px; }}",
           f"{W} #pomo > widget > #image.empty {{ margin: 0; }}",
           f"{W} #custom-pomodoro {{ padding: 0 0 0 {g['rn']}px; margin: 0 {g['half']}px 0 0; }}",
           f"{W} #mpris {{ padding: 0 8px 0 0; margin-left: {g['half']}px; }}",
           f"{W} #custom-cava {{ padding: 0; margin-right: {g['half']}px; }}",
           f"{W} #privacy, {W} #custom-mic {{ padding: 0 4px; margin-left: 2px; }}",
           # QUICK SETTINGS: the Arch logo on its own faint capsule, like #media (2026-12-09)
           # padding is uneven on purpose: it centres the glyph's INK (qs_geom). @wb_hairline
           # (white at 8 %), not alpha(currentColor), which the sky-blue logo would tint. The
           # colours, the hover glow and the attention dot are in style.css.
           f"{W} #custom-qs {{ font-size: {QG['fs']}px; padding: 0 {QG['pr']}px 0 {QG['pl']}px;"
           f" margin: {g['sv'] + 2}px 0 {g['sv'] + 2}px {g['ig']}px;"
           f" border-radius: {QG['r']}px; background-color: @wb_hairline; }}",
           # FADED TEXT (Contrast): the parent's colour at an alpha, so themes still colour it.
           # Hover (#c8c8c8) and the active workspace (white) keep their style.css colours.
           f"{W} #workspaces button:not(.active):not(:hover)"
           f" {{ color: alpha(currentColor, {fade(st, -10) / 100:.2f}); }}",
           ", ".join(f"{W} {s}" for s in ("#custom-audio.muted", "#bluetooth.off",
                                          "#bluetooth.disabled", "#custom-bt.off",
                                          "#custom-pomodoro.paused", "#custom-ai.stale",
                                          "#custom-ai.error"))
           + f" {{ color: alpha(currentColor, {fade(st) / 100:.2f}); }}"]
    G, E_ = ground(st), edge(st)
    if look == "pill":
        M, E, r, ig, sv = pill_half(st, g), max(6, g["r"] // 2), g["r"], g["ig"], g["sv"]
        hair = f"1px solid {E_}"
        out += [f"{W}.top, {W}.bottom {{ background: transparent; border: none; }}",
                f"{W} .modules-left, {W} .modules-right, {W} .modules-center"
                f" {{ padding: 0; margin: 0; }}",
                f"{W} #custom-spacer-l, {W} #custom-spacer-r {{ min-width: 0; }}",
                # the three pieces of the pill (colours are @define-color names from style.css)
                f"{W} #{L}, {W} #{C}, {W} #{R} {{ background: {G}; margin: 0;"
                f" border-top: {hair}; border-bottom: {hair}; }}",
                f"{W} #{L} {{ border-left: {hair}; border-radius: {r}px 0 0 {r}px;"
                # the LEFT half hugs its content (2026-12-10): a min-width here left a gap
                # beside the clock whenever its content was narrower than the right half's
                f" padding: 0 0 0 {E}px; min-width: {M if st['pill_width'] else 0}px; }}",
                f"{W} #{C} {{ border-radius: 0; padding: 0; }}",
                # an EVEN clock width: GTK centres the centre piece at (screen - w) / 2 and drops
                # the half pixel when w is odd, leaving a 1 px seam beside the clock
                f"{W} #custom-phrase {{ min-width: {clock_even(g)}px; }}",
                f"{W} #{R} {{ border-right: {hair}; border-radius: 0 {r}px {r}px 0;"
                f" padding: 0 {E}px 0 {clock_gap_r(g)}px;"
                # the RIGHT half hugs its content too (2026-12-10, evening): with min-width M
                # the logo sat up to 26 px in from the pill's end. Each half moves only its end.
                f" min-width: {M if st['pill_width'] else 0}px; }}",
                # sections: close in the left half (ig), SP between system and controls
                f"{W} #workspaces, {W} #ai, {W} #system, {W} #controls {{ margin: {sv}px 0;"
                f" padding: 0 4px; }}",
                f"{W} #workspaces {{ margin-right: {ig}px; }}",
                f"{W} #ai {{ margin-left: {ig}px; }}",
                f"{W} #controls {{ margin-left: {g['SP']}px; }}",
                f"{W} #pomo > widget > #image {{ margin-left: {ig}px; }}",
                f"{W} #pomo > widget > #image.empty {{ margin: 0; }}",
                f"{W} #custom-pomodoro {{ margin: 0 4px 0 0; }}",
                # MEDIA: its own faint grey pill. No padding on the group (with no player it is
                # 0 px wide and paints nothing); the inner edges are the members' margins.
                f"{W} #media {{ background: alpha(currentColor, 0.08); margin: {sv + 2}px 0;"
                f" border-radius: {max(6, r - 5)}px; }}",
                f"{W} #media:hover {{ background: alpha(currentColor, 0.14); }}",
                f"{W} #mpris {{ margin-left: 8px; padding: 0 8px 0 0; }}",
                f"{W} #custom-cava {{ margin-right: 8px; }}"]
    elif look == "islands":
        isl = ", ".join(f"{W} #{L} {s}" for s in ("#workspaces", "#ai", "#system")) \
            + f", {W} #{R} #controls, {W} #{C} #custom-phrase"
        out += [f"{isl} {{ margin: {g['m']}px {g['half']}px; padding: 0 10px;"
                f" border-radius: {g['r']}px; }}",
                f"{W} #{L} #media, {W} #{L} #pomo, {W} #{R} #media, {W} #{R} #pomo"
                f" {{ margin: {g['m']}px {g['half']}px; border-radius: {g['r']}px; }}",
                f"{W} #{C} #custom-phrase {{ padding: 0 {g['cp']}px; }}",
                f"{W} #custom-spacer-l, {W} #custom-spacer-r {{ min-width: 0; }}",
                f"{W} .modules-left {{ margin-left: 6px; }}",
                f"{W} .modules-right {{ margin-right: 6px; }}",
                # Contrast: the islands' ground and edge. `window#waybar` makes these outrank
                # style.css's hover lift (#isl-l #ai:hover), so the islands that lift on hover
                # take this ground only while NOT hovered (verified in GTK3, 2026-12-10).
                f"{isl} {{ border: 1px solid {E_}; }}",
                f"{W} #{L} #workspaces, {W} #{L} #system, {W} #{R} #controls {{ background: {G}; }}",
                f"{W} #{L} #ai:not(:hover), {W} #{C} #custom-phrase:not(:hover)"
                f" {{ background: {G}; }}",
                f"{W} #{L} #media, {W} #{L} #pomo, {W} #{R} #media, {W} #{R} #pomo"
                f" {{ box-shadow: inset 0 0 0 1px {E_}; }}",
                f"{W} #{L} #media:not(:hover), {W} #{L} #pomo:not(:hover),"
                f" {W} #{R} #media:not(:hover), {W} #{R} #pomo:not(:hover) {{ background: {G}; }}"]
    else:  # classic
        cap = ", ".join(f"{W} #{L} {s}" for s in ("#workspaces", "#ai", "#system", "#media", "#pomo")) \
            + f", {W} #{R} #controls, {W} #{R} #media"
        out += [f"{cap} {{ margin: {g['sv']}px {g['half']}px; padding: 0 8px;"
                f" border-radius: {max(6, (g['H'] - 2 * g['sv']) // 2 - 2)}px; }}",
                f"{W} .modules-left, {W} .modules-right {{ margin: 0; }}",
                f"{W} #{L} {{ padding-left: 8px; }}", f"{W} #{R} {{ padding-right: 8px; }}"]
    return "\n".join(out) + "\n"


def render(st: dict):
    g = geom(st)
    head = ("// GENERATED by waybar/scripts/bar-look.py from ~/.local/state/waybar-look/state.json\n"
            "// (Settings > Waybar). Included by config.jsonc; edits here are overwritten.\n")
    _write(os.path.join(OUTDIR, "look.jsonc"), head + json.dumps(config(st, g), indent=1, ensure_ascii=False) + "\n")
    _write(os.path.join(OUTDIR, "look.css"), css(st, g))
    _write(os.path.join(OUTDIR, "look.env"), env(st))
    _write(os.path.join(os.path.dirname(STATE), "qs-zone.json"),
           json.dumps({**qs_zone(st, g), "edge": bar_position()}) + "\n")


CAL_QS = 1     # px: the measured capsule sits this much right of the formula (grim, 2026-12-10)


def qs_zone(st: dict, g: dict) -> dict:
    """Where the Arch-logo capsule is, as offsets from the bar's centre (2026-12-10): read by
    hypr/panels/qs-hover (opens Quick Settings on hover) and the card's hover mode (closes it
    when the pointer leaves logo and card). Pill look only -- there the clock is the screen's
    centre and the right half is its at-rest content estimate wide. That is only the fallback:
    the half hugs its content (a headset battery, the mic / screen-share alerts move the logo),
    so hypr/panels/qs_zone.py shifts this zone to the logo's live position, read over AT-SPI.
    x is padded 3 px; end = the pill's right end.
    Measured against the real bar: capsule 1486-1512 px, pill end 1521 px on a 1920 px screen
    at Medium (formula 1485-1512 / 1521 with CAL_QS), before clock_gap_r() moved both 8 px right."""
    if st["look"] != "pill" or not st["show"].get("quicksettings", True):
        return {"x": None}
    E = max(6, g["r"] // 2)
    # a fixed Pill width can give the right half a min-width below its content; GTK then sizes
    # it to the content, so the larger of the two places the logo. This is the AT-REST place:
    # the right half hugs its content, so qs_zone.py moves it to the logo's live position.
    half = max(pill_right_half(st, g), estimate_halves(st, g)[1])
    end = (clock_even(g) + 2 * g["cp"]) / 2 + clock_gap_r(g) + half + E + 1 + CAL_QS
    inner = end - 1 - E
    w = qs_geom(st, g)["w"]
    return {"x": [round(inner - w - 3), round(inner + 3)], "end": round(end)}


# -- restart (debounced) ------------------------------------------------------------------------
def restart_later():
    """A slider drag calls `set` many times: each one writes a token and a detached waiter
    restarts the bar 0.7 s later only if the token is still its own -- one restart per burst.
    Serialised with the theme engine's lock; never SIGUSR2 (troubleshooting/waybar-reload-crash)."""
    if os.environ.get("WAYBAR_LOOK_NO_RESTART"):
        return
    tok = f"{time.time_ns()}"
    _write(TOKEN, tok)
    subprocess.Popen([sys.executable, os.path.abspath(__file__), "_restart", tok],
                     start_new_session=True, stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def _restart(tok: str):
    time.sleep(0.7)
    try:
        if open(TOKEN, encoding="utf-8").read().strip() != tok:
            return
    except OSError:
        return
    subprocess.run(["flock", LOCK, "sh", "-c",
                    "killall -w waybar 2>/dev/null; sleep 0.4; hyprctl dispatch exec waybar; sleep 1"])


# -- CLI ----------------------------------------------------------------------------------------
def get(st: dict, key: str) -> str:
    if key.startswith("show."):
        return "true" if st["show"].get(key[5:], False) else "false"
    if key == "size":
        return size_name(st)
    if key in BOOLS:
        return "true" if st[key] else "false"
    return str(st[key])


def set_(st: dict, key: str, val: str):
    if key.startswith("show."):
        item = key[5:]
        if item not in ITEMS:
            raise SystemExit(f"bar-look: unknown item '{item}'")
        st["show"][item] = val.lower() in ("1", "true", "on", "yes")
    elif key == "look":
        if val not in LOOKS:
            raise SystemExit(f"bar-look: look must be one of {', '.join(LOOKS)}")
        st["look"] = val
    elif key == "size":
        if val == "custom":
            return                     # choosing "Custom" just keeps the current numbers
        if val not in PRESETS:
            raise SystemExit(f"bar-look: size must be one of {', '.join(PRESETS)} or custom")
        st.update(PRESETS[val])
    elif key == "font_family":
        if val not in FAMILIES:
            raise SystemExit(f"bar-look: font_family must be one of {', '.join(FAMILIES)}")
        st[key] = val
    elif key == "pill_edge":
        if val not in EDGES:
            raise SystemExit(f"bar-look: pill_edge must be one of {', '.join(EDGES)}")
        st[key] = val
    elif key == "font_weight":
        if val not in WEIGHTS:
            raise SystemExit(f"bar-look: font_weight must be one of {', '.join(WEIGHTS)}")
        st[key] = val
    elif key in BOOLS:
        st[key] = val.lower() in ("1", "true", "on", "yes")
    elif key in LIMITS:
        lo, hi = LIMITS[key]
        st[key] = max(lo, min(hi, int(round(float(val)))))
    else:
        raise SystemExit(f"bar-look: unknown key '{key}'")


def main(argv):
    if not argv:
        print(__doc__)
        return 2
    cmd = argv[0]
    if cmd == "_restart":
        _restart(argv[1])
        return 0
    st = load()
    if cmd == "get" and len(argv) == 2:
        print(get(st, argv[1]))
    elif cmd == "status":
        print(json.dumps({**st, "size": size_name(st)}, indent=1))
    elif cmd == "set" and len(argv) == 3:
        set_(st, argv[1], argv[2])
        save(st)
        render(st)
        restart_later()
    elif cmd == "apply":
        render(st)
        if "--no-restart" not in argv:
            restart_later()
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
