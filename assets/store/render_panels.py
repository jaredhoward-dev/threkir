#!/usr/bin/env python3
"""Compose the captioned store panels from the raw captures.

Reads panels.json (the listing order, each panel's kind, ground, capture
theme, crops, callout and claims, the target sizes and the Play experiment's
variants), every captions/<locale>.json (but panels.json's deferred_locales),
and per target a capture directory
holding the PNGs, bounds.json (where each section sits in each capture) and
numbers.json (the numbers the screens show). Builds one SVG per panel, target
and locale, renders it with Inkscape, and writes
<out>/<locale>/<target>/<NN>-<panel>.png, numbered in listing order, plus
<out>/<locale>/<target>-<variant>/ for each experiment variant.

A panel's kind is "cards" (the default: a rounded card of cropped screen
sections), "device" (one capture, whole-width, in the phone frame drawn in
device-frame.svg and exported by gen-device-frame.sh), "watch" (a framed
phone capture with a watch screen beside it: Play's from the committed Wear
OS renders in a round frame, the App Store's from the watchOS simulator
capture in a rectangular one; frames under watch/), "watches" (three round
watch screens and no phone: a large one and two smaller beside it) or "opener" (the brand
ground, the app icon's mark and the wordmark, and the headline; no capture).

It fails, writing nothing for that locale, when a caption types a number,
names a number its panel's screen does not show, makes a claim the numbers do
not support (store_numbers.py), breaks a store listing rule, needs a headline
smaller than 0.094 of the panel width to fit, or puts text on a ground at
under 4.5:1. Every PNG is checked for the exact target size and 8-bit RGB
with no alpha before the script exits 0. Run it through
gen-store-screenshots.sh, which points fontconfig at the repo's Manrope and
the Japanese fallback face in fonts/ (panels.json's locale_fonts).

Standard library only:
  python3 assets/store/render_panels.py --captures play-phone=DIR \\
      [--captures appstore-6.9=DIR] --out DIR [--locale en] [--target T] \\
      [--appstore-from-android] [--keep-svg]
"""
from __future__ import annotations

import argparse
import json
import math
import shutil
import struct
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from pathlib import Path
from xml.sax.saxutils import escape

sys.path.insert(0, str(Path(__file__).resolve().parent))
from font_metrics import missing_glyphs, text_width  # noqa: E402
from store_numbers import DataError, Numbers, resolve_caption  # noqa: E402

HERE = Path(__file__).resolve().parent

# Layout, from the concept C style frames. Lengths are Play panel px and
# scale with k = W / 1080, so both targets keep the same proportions.
HEAD_W = 0.104            # headline size, fraction of W
HEAD_MIN_W = 0.094        # below this a line must be rewritten, not shrunk
KICKER_W = 0.048
SUBLINE_W = 0.034
MARGIN = 80               # headline x
LEAD = 1.07               # line step, in headline sizes
FIRST_BASELINE = 268      # the same on every panel
KICKER_RISE = 1.14        # kicker baseline above the first, in headline sizes
CARD_X, CARD_Y, CARD_BOTTOM = 60, 470, 80
CARD_RADIUS = 44
FADE = 150
OVERHANG = 24             # a lifted element's reach past the card, each side
SHADOW_BLUR, SHADOW_DY = 16, 10
MAX_EMPTY = 200           # more bare ground than this under a card is reported
MIN_CONTRAST = 4.5

GROUND_TEXT = {
    "dark": {"headline": "#FFFFFF", "kicker": "#B9A7E8", "accent": "#EC8B7A"},
    "ramp": {"headline": "#FFFFFF", "kicker": "#FFFFFF", "accent": None},
    "light": {"headline": "#1A1722", "kicker": "#5B4B8A", "accent": "#C24E24"},
}
CARD_EDGE = {"dark": ("#FFFFFF", 0.12), "ramp": None, "light": ("#1A1722", 0.10)}
SHADOW = {"dark": ("#000000", 0.55), "ramp": ("#000000", 0.45), "light": ("#1A1722", 0.16)}

# The app's own colour roles (packages/ui_kit app_theme.dart), for the
# callout rows the renderer draws from numbers.json.
THEMES = {
    "dark": dict(bg="#121117", on="#F3F1F7", muted="#C6C2CF", primary="#F08A5D", on_primary="#1A0E08",
                 danger="#EC8B7A", on_danger="#121117", success="#8CC49B", on_success="#121117",
                 warning="#E6A23C", on_warning="#121117", container="#36323F", outline="#736D85"),
    "light": dict(bg="#FAF9FB", on="#1A1722", muted="#504B5B", primary="#C24E24", on_primary="#FFFFFF",
                  danger="#A93B2E", on_danger="#FAF9FB", success="#2E6B3C", on_success="#FAF9FB",
                  warning="#8A5712", on_warning="#FAF9FB", container="#E6E1E9", outline="#8A8496"),
}
# The device panel: a full-screen capture inside the committed phone frame
# (device-frame.svg, exported by gen-device-frame.sh), at most this share of
# the panel width.
FRAME_SVG = HERE / "device-frame.svg"
FRAME_PNG = HERE / "device-frame.png"
DEVICE_MAX_W = 0.82

# The watch panel: the phone (as the device panel draws it) on the left, and
# a watch beside it overlapping its lower right, in one of the frames under
# watch/ (drawn in watch-frame-<shape>.svg, exported by gen-watch-frames.sh).
WATCH_DIR = HERE / "watch"
WATCH_SHAPES = ("round", "rect")
WATCH_PHONE_MAX_W = 0.62  # the phone's width cap, share of W
WATCH_W = 0.46            # the watch frame's width, share of W
WATCH_DROP = 0.06         # watch bottom above the phone's, share of phone height

# The watches panel: a large round watch on the headline margin and two
# smaller ones on the right margin, above and below its centre, their cases
# tucked this far under its case.
WATCHES_HERO_W = 0.65     # the large watch frame's width, share of W
WATCHES_SIDE_W = 0.40     # each smaller frame's width, share of W
WATCHES_TUCK = 16

# The opener: the app icon's mark (assets/icon.svg) and the wordmark beside
# it, as the feature graphic sets them, above the headline.
ICON_SVG = HERE.parent / "icon.svg"
MARK_BOX = (30.0, 10.0, 49.0, 80.0)  # the mark path's bounds: x, y, w, h
MARK_H = 0.2              # mark height, fraction of W
WORDMARK = "Threkir"
WORDMARK_H = 0.47         # wordmark size, fraction of the mark height
OPENER_GAP = 0.09         # mark bottom to headline cap top, fraction of W
OPENER_LIFT = 0.04        # the block sits this share of H above centre

CONFIDENCE_ROLE = {"high": "success", "moderate": "warning", "low": "danger"}
SLOWEST_BAR_FRACTION = 0.4  # run_detail_screen.dart: slowest = 40% of the lane
DIM_OPACITY = 0.55          # spec open issue 1: dim the context, not the hero


class RenderError(Exception):
    pass


# ----------------------------------------------------------------- utilities

def png_header(path: Path) -> tuple[int, int, int, int]:
    """(width, height, bit depth, colour type) from a PNG's IHDR chunk."""
    with path.open("rb") as f:
        head = f.read(26)
    if head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        raise RenderError(f"{path} is not a PNG")
    width, height = struct.unpack(">II", head[16:24])
    return width, height, head[24], head[25]


def f1(v: float) -> str:
    return f"{v:.1f}"


def font_family(fallback: str | None) -> str:
    return f"Manrope, '{fallback}'" if fallback else "Manrope"


def text(x, y, s, size, weight, fill, anchor="start", tracking=0.0, fallback=None):
    ls = f' letter-spacing="{tracking:.2f}"' if tracking else ""
    return (f'<text x="{f1(x)}" y="{f1(y)}" font-family="{font_family(fallback)}" font-size="{f1(size)}" '
            f'font-weight="{weight}" fill="{fill}" text-anchor="{anchor}"{ls}>{escape(s)}</text>')


def rect(x, y, w, h, fill, rx=0.0, extra=""):
    return (f'<rect x="{f1(x)}" y="{f1(y)}" width="{f1(w)}" height="{f1(h)}" rx="{f1(rx)}" '
            f'fill="{fill}"{extra}/>')


def mid_baseline(top, box_h, size):
    """The baseline that centres Manrope's figures and caps (cap height ~0.72 em)."""
    return top + box_h / 2 + 0.36 * size


# -------------------------------------------------------------- the grounds

def _hex(c: str) -> tuple[float, float, float]:
    c = c.lstrip("#")
    return tuple(int(c[i:i + 2], 16) / 255 for i in (0, 2, 4))


def _stops(stops, t):
    """Colour and opacity at t along [(offset, hex, opacity), ...]."""
    if t <= stops[0][0]:
        return _hex(stops[0][1]), stops[0][2]
    for (o0, c0, a0), (o1, c1, a1) in zip(stops, stops[1:]):
        if t <= o1:
            u = (t - o0) / (o1 - o0) if o1 > o0 else 1.0
            a, b = _hex(c0), _hex(c1)
            return tuple(a[i] + (b[i] - a[i]) * u for i in range(3)), a0 + (a1 - a0) * u
    return _hex(stops[-1][1]), stops[-1][2]


def _over(base, colour, alpha):
    return tuple(base[i] * (1 - alpha) + colour[i] * alpha for i in range(3))


NIGHT = [(0, "#241A35", 1), (0.6, "#121117", 1)]
GLOW = [(0, "#C24E24", 0.42), (0.45, "#A8426A", 0.22), (1, "#5B4B8A", 0)]
RAMP = [(0, "#C24E24", 1), (0.5, "#A8426A", 1), (1, "#5B4B8A", 1)]
DAY = [(0.12, "#FFFFFF", 1), (1, "#EEE8F4", 1)]
DAYGLOW = [(0, "#F08A5D", 0.32), (0.5, "#A8426A", 0.12), (1, "#5B4B8A", 0)]


def ground_colour(ground: str, W: int, H: int, x: float, y: float):
    """The ground's colour at (x, y), computed from the same gradients the SVG
    draws, so text contrast is measured without rendering."""
    if ground == "dark":
        base, _ = _stops(NIGHT, y / H)
        c, a = _stops(GLOW, math.hypot(x - 0.92 * W, y + 0.03 * H) / (0.95 * W))
        return _over(base, c, a)
    if ground == "ramp":
        base, _ = _stops(RAMP, (x * W + y * H) / (W * W + H * H))
        return _over(base, (0, 0, 0), 0.35 * y / H)
    base, _ = _stops(DAY, y / H)
    c, a = _stops(DAYGLOW, math.hypot(x - W, y - H) / (1.15 * W))
    return _over(base, c, a)


def luminance(rgb) -> float:
    lin = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in rgb]
    return 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2]


def contrast(a, b) -> float:
    la, lb = luminance(a), luminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


def worst_contrast(ground, W, H, box, colour) -> float:
    x, y, w, h = box
    worst = 99.0
    for i in range(13):
        for j in range(7):
            bg = ground_colour(ground, W, H, x + w * i / 12, y + h * j / 6)
            worst = min(worst, contrast(_hex(colour), bg))
    return round(worst, 2)


def ground_defs(ground: str, W: int, H: int) -> str:
    def lin(gid, x2, y2, stops, units="userSpaceOnUse"):
        s = "".join(f'<stop offset="{o}" stop-color="{c}" stop-opacity="{a}"/>' for o, c, a in stops)
        return f'<linearGradient id="{gid}" x1="0" y1="0" x2="{x2}" y2="{y2}" gradientUnits="{units}">{s}</linearGradient>'

    def rad(gid, cx, cy, r, stops):
        s = "".join(f'<stop offset="{o}" stop-color="{c}" stop-opacity="{a}"/>' for o, c, a in stops)
        return (f'<radialGradient id="{gid}" cx="{f1(cx)}" cy="{f1(cy)}" r="{f1(r)}" '
                f'gradientUnits="userSpaceOnUse">{s}</radialGradient>')

    if ground == "dark":
        defs = lin("g1", 0, H, NIGHT) + rad("g2", 0.92 * W, -0.03 * H, 0.95 * W, GLOW)
    elif ground == "ramp":
        defs = lin("g1", W, H, RAMP) + lin("g2", 0, 1, [(0, "#000000", 0), (1, "#000000", 0.35)],
                                           "objectBoundingBox")
    else:
        defs = lin("g1", 0, H, DAY) + rad("g2", W, H, 1.15 * W, DAYGLOW)
    k = W / 1080
    colour, opacity = SHADOW[ground]
    # Inkscape ignores feDropShadow, so the lift is built from its parts.
    lift = (f'<filter id="lift" x="-10%" y="-20%" width="120%" height="160%">'
            f'<feGaussianBlur in="SourceAlpha" stdDeviation="{f1(SHADOW_BLUR * k)}"/>'
            f'<feOffset dy="{f1(SHADOW_DY * k)}" result="b"/>'
            f'<feFlood flood-color="{colour}" flood-opacity="{opacity}"/>'
            '<feComposite in2="b" operator="in" result="s"/>'
            '<feMerge><feMergeNode in="s"/><feMergeNode in="SourceGraphic"/></feMerge></filter>')
    return defs + lift


# --------------------------------------------------------------- captures

@dataclass
class Capture:
    name: str
    path: Path
    width: int
    height: int
    dpr: float
    theme: str
    sections: dict[str, tuple[float, float, float, float]]
    colours: dict[str, str] = field(default_factory=dict)
    # Widgets that must never show in a crop (the coach's usage banner),
    # recorded by the capture suite wherever they were on screen.
    forbidden: dict[str, tuple[float, float, float, float]] = field(default_factory=dict)

    def section(self, name: str):
        return self.sections.get(name)


def load_capture_dir(directory: Path) -> tuple[dict[str, Capture], Numbers]:
    bounds_path = directory / "bounds.json"
    numbers_path = directory / "numbers.json"
    for p in (bounds_path, numbers_path):
        if not p.is_file():
            raise RenderError(f"{p} is missing; the capture suite writes it beside the PNGs (README.md)")
    bounds = json.loads(bounds_path.read_text())
    if bounds.get("schema") != 1:
        raise RenderError(f"{bounds_path}: schema should be 1")
    entries = dict(bounds.get("captures", {}))
    # The watchOS capture (watch/capture-watchos.sh) runs in its own job and
    # writes its own index, which lands in the same directory.
    watch_path = directory / "watch.json"
    if watch_path.is_file():
        watch = json.loads(watch_path.read_text())
        if watch.get("schema") != 1:
            raise RenderError(f"{watch_path}: schema should be 1")
        clash = set(watch.get("captures", {})) & set(entries)
        if clash:
            raise RenderError(f"{watch_path} and {bounds_path} both name {sorted(clash)}")
        entries.update(watch.get("captures", {}))
    captures = {}
    for name, entry in entries.items():
        path = directory / entry.get("file", f"{name}.png")
        if not path.is_file():
            raise RenderError(f"{bounds_path} names {path.name}, which is not in {directory}")
        w, h, _, _ = png_header(path)
        boxes = {}
        for key in ("sections", "forbidden"):
            boxes[key] = {}
            for sname, r in entry.get(key, {}).items():
                if len(r) != 4 or r[2] <= 0 or r[3] <= 0:
                    raise RenderError(f"{bounds_path}: {name}.{sname} should be [x, y, w, h] with a positive size")
                if r[0] < 0 or r[1] < 0 or r[0] + r[2] > w + 0.5 or r[1] + r[3] > h + 0.5:
                    raise RenderError(f"{bounds_path}: {name}.{sname} {r} runs outside the {w}x{h} capture")
                boxes[key][sname] = tuple(float(v) for v in r)
        sections = boxes["sections"]
        if entry.get("theme") not in THEMES:
            raise RenderError(f"{bounds_path}: {name}.theme should be dark or light")
        captures[name] = Capture(name, path.resolve(), w, h, float(entry["dpr"]), entry["theme"], sections,
                                 entry.get("colours", {}), boxes["forbidden"])
    try:
        numbers = Numbers(json.loads(numbers_path.read_text()), str(numbers_path))
    except DataError as e:
        raise RenderError(str(e)) from e
    return captures, numbers


# ------------------------------------------------------------ the stack

@dataclass
class ImagePiece:
    capture: Capture
    x0: float
    y0: float
    x1: float
    y1: float
    scale: float
    dims: list[tuple[float, float]]

    @property
    def height(self):
        return (self.y1 - self.y0) * self.scale


@dataclass
class LiftPiece:
    """A captured card lifted out of the list at its captured scale, on a box
    of its own colour that overhangs the panel card on both sides."""
    capture: Capture
    box: tuple[float, float, float, float]  # the section, capture px
    scale: float
    radius: float
    fill: str | None  # the card's own colour, widening it past its capture

    @property
    def height(self):
        return self.box[3] * self.scale


@dataclass
class GapPiece:
    height: float


@dataclass
class CalloutPiece:
    kind: str
    height: float
    s: float          # panel px per dp
    margin: float
    fill: str | None = None  # the box colour, when the row sat on a card


def _crop_rect(crop: dict, cap: Capture, target: str, dpr_px):
    """(x0, y0, x1, y1) in capture px, from sections or the explicit fallback
    rect; None when an optional crop's sections are missing."""
    first, last = cap.section(crop.get("from", "")), cap.section(crop.get("to", crop.get("from", "")))
    if first and last:
        top, bottom = first[1], last[1] + last[3]
        # A pad stops at a neighbouring section, so it never shows a sliver
        # of the card above or the title below, or reaches a forbidden widget.
        stops = list(cap.sections.values()) + list(cap.forbidden.values())
        above = [r[1] + r[3] for r in stops if r[1] + r[3] <= top + 0.5]
        below = [r[1] for r in stops if r[1] >= bottom - 0.5]
        y0 = max([top - crop.get("pad_top_dp", 0) * dpr_px, 0.0] + above)
        y1 = min([bottom + crop.get("pad_bottom_dp", 0) * dpr_px, float(cap.height)] + below)
        return 0.0, y0, float(cap.width), y1
    fallback = crop.get("rect")
    if isinstance(fallback, dict):
        fallback = fallback.get(target)
    if fallback:
        x, y, w, h = fallback
        return float(x), float(y), float(x + w), float(y + h)
    if crop.get("optional"):
        return None
    raise RenderError(f"capture {cap.name!r} has no section {crop.get('from')!r}/{crop.get('to')!r} "
                      f"and the crop gives no fallback rect")


def _rows(cap: Capture, prefix: str, y0: float, y1: float):
    """The `<prefix><n>` sections inside [y0, y1], by n."""
    found = []
    for name, r in cap.sections.items():
        if name.startswith(prefix) and name[len(prefix):].isdigit() and r[1] >= y0 - 0.5 and r[1] + r[3] <= y1 + 0.5:
            found.append((int(name[len(prefix):]), r))
    return sorted(found)


def build_stack(panel: dict, target: str, captures: dict[str, Capture], values: dict, card_w: float, k: float):
    crops = panel["crops"]
    if isinstance(crops, dict):
        crops = crops.get(target, crops.get("default"))
    callout = panel.get("callout")
    callout_section = callout["section"].format_map(_Dotted(values)) if callout else None
    callout_done = False
    pieces = []
    for crop in crops:
        cap = captures.get(crop["capture"])
        if cap is None:
            if crop.get("optional"):
                continue
            raise RenderError(f"{panel['id']}: no capture {crop['capture']!r} in bounds.json")
        if cap.theme != panel["theme"]:
            raise RenderError(f"{panel['id']}: capture {cap.name!r} is {cap.theme}, the panel needs {panel['theme']}")
        if panel.get("column_dp") and abs(cap.width / cap.dpr - panel["column_dp"]) > 1:
            raise RenderError(f"{panel['id']}: capture {cap.name!r} is {cap.width / cap.dpr:.0f} dp wide; "
                              f"the panel needs {panel['column_dp']} dp (spec: screen scale)")
        r = _crop_rect(crop, cap, target, cap.dpr)
        if r is None:
            continue
        x0, y0, x1, y1 = r
        for fname, f in cap.forbidden.items():
            if f[1] < y1 - 0.5 and f[1] + f[3] > y0 + 0.5 and f[0] < x1 and f[0] + f[2] > x0:
                raise RenderError(f"{panel['id']}: the crop of {cap.name!r} ({crop.get('from')} to "
                                  f"{crop.get('to', crop.get('from'))}) shows {fname}; crop it out, never "
                                  f"hide it in the app (spec, demo data item 2)")
        if crop.get("gap_px") and pieces:
            pieces.append(GapPiece(crop["gap_px"] * k))
        scale = card_w / (x1 - x0)
        if crop.get("lift"):
            sec = cap.section(crop["from"])
            if sec is None:
                raise RenderError(f"{panel['id']}: a lifted crop needs the section {crop['from']!r}")
            pieces.append(LiftPiece(cap, sec, scale, 12 * cap.dpr * scale, cap.colours.get(crop["from"])))
            continue
        # Cut-outs inside this crop: split rows outside the window, and the
        # row a callout replaces. Each is (top, bottom, replacement or None).
        cuts = []
        window = crop.get("window")
        if window:
            rows = _rows(cap, window.get("prefix", "split-row-"), y0, y1)
            if len(rows) > window["max"]:
                centre = int(values["slowest.km"])
                keep = range(centre - window["before"], centre + window["after"] + 1)
                drop = [r for n, r in rows if n not in keep]
                for r in drop:
                    cuts.append((r[1], r[1] + r[3], None))
        if callout and not callout_done:
            sec = cap.section(callout_section)
            if sec and y0 <= sec[1] and sec[1] + sec[3] <= y1:
                s = cap.dpr * scale
                h, margin = callout_height(callout, s)
                cuts.append((sec[1], sec[1] + sec[3],
                             CalloutPiece(callout["kind"], h, s, margin, cap.colours.get(callout_section))))
                callout_done = True
        cuts.sort(key=lambda c: c[0])
        dim_prefixes = panel.get("dim", [])
        cursor = y0
        for top, bottom, replacement in cuts + [(y1, y1, None)]:
            if top > cursor:
                dims = [(r[1], r[1] + r[3]) for p in dim_prefixes for _, r in _rows(cap, p, cursor, top)]
                pieces.append(ImagePiece(cap, x0, cursor, x1, top, scale, dims))
            if replacement is not None:
                pieces.append(replacement)
            cursor = max(cursor, bottom)
    if callout and not callout_done:
        raise RenderError(f"{panel['id']}: the callout's row {callout_section!r} is in none of the panel's crops")
    return pieces


class _Dotted(dict):
    """str.format_map over 'a.b' keys: '{slowest.km}' reads values['slowest.km']."""

    def __init__(self, values):
        super().__init__()
        self.values = values

    def __missing__(self, key):
        return _Attr(self.values, key)


class _Attr:
    def __init__(self, values, prefix):
        self.values, self.prefix = values, prefix

    def __getattr__(self, name):
        key = f"{self.prefix}.{name}"
        if key not in self.values:
            raise RenderError(f"unknown placeholder {{{key}}} in a callout section name")
        return self.values[key]


# ------------------------------------------------------------- callouts

def callout_height(callout: dict, s: float) -> tuple[float, float]:
    mag = callout["scale"]
    if callout["kind"] == "split":
        bar_h = 26 * s * mag * 0.9
        return bar_h + 2 * (4 * s * mag * 0.5) + 14 * s, 6 * s
    if callout["kind"] == "predictor":
        return 20 * s * mag + 2 * 10 * s, 0.0
    raise RenderError(f"unknown callout kind {callout['kind']!r}")


def _outline(T: dict, s: float) -> str:
    return f' stroke="{T["outline"]}" stroke-width="{f1(1.2 * s)}"'


def split_callout(piece: CalloutPiece, top: float, x: float, w: float, mag: float, numbers: Numbers, T: dict):
    """The slowest km, rebuilt at `mag` times its row and lifted out of the
    list. The duration lane is dropped: for a whole km it repeats the pace."""
    s = piece.s
    m_t = mag * 0.88
    box_h = piece.height
    out = [f'<g filter="url(#lift)">{rect(x, top, w, box_h, T["bg"], 12 * s, _outline(T, s))}</g>']
    slow = numbers.slowest
    label = numbers.labels.get("grade_adj", "Grade-adj.")
    inner_l, inner_r = x + 20 * s, x + w - 20 * s
    tick_size, lbl_size, gap_size, lab_size = 14 * s * m_t, 11 * s * 1.7, 14 * s * m_t, 12 * s * m_t
    gap_w = max(text_width(slow["gap"], gap_size, 400), text_width(label, lbl_size, 500, 0.5 * s))
    tick_w = text_width(str(slow["km"]), tick_size, 600) + 10 * s
    bar_l = inner_l + tick_w + 8 * s
    bar_r = inner_r - gap_w - 12 * s
    lab_w = text_width(slow["raw"], lab_size, 600) + 2 * 8 * s * 1.6
    bar_w = max((bar_r - bar_l) * SLOWEST_BAR_FRACTION, lab_w)
    bar_h = 26 * s * mag * 0.9
    bt = top + (box_h - bar_h) / 2
    out.append(text(inner_l + tick_w / 2 - 5 * s, mid_baseline(bt, bar_h, tick_size), str(slow["km"]),
                    tick_size, 600, T["muted"], "middle"))
    out.append(rect(bar_l, bt, bar_w, bar_h, T["danger"], 4 * s * 1.8))
    out.append(text(bar_l + 8 * s * 1.6, mid_baseline(bt, bar_h, lab_size), slow["raw"], lab_size, 600,
                    T["on_danger"]))
    value_base = bt + bar_h * 0.9
    out.append(text(inner_r, value_base, slow["gap"], gap_size, 400, T["muted"], "end"))
    out.append(text(inner_r, value_base - gap_size * 0.86 - 6 * s, label, lbl_size, 500, T["muted"], "end",
                    0.5 * s))
    return "\n".join(out)


def predictor_callout(piece: CalloutPiece, top: float, x: float, w: float, mag: float, numbers: Numbers,
                      T: dict, fill: str):
    """The Half rung, rebuilt at `mag` times and lifted, all four columns
    kept, the confidence chip in its own colour."""
    s = piece.s
    rung = numbers.rungs["half"]
    out = [f'<g filter="url(#lift)">{rect(x, top, w, piece.height, fill, 12 * s, _outline(T, s))}</g>']
    inner_l, inner_r = x + 20 * s, x + w - 20 * s
    while True:
        size, chip_size = 14 * s * mag, 11 * s * mag
        chip_w = text_width(rung["confidence_label"], chip_size, 700) + 2 * 8 * s * mag
        widths = [text_width(rung["distance"], size, 600), text_width(rung["time"], size, 700),
                  text_width(rung["pace"], size, 400), chip_w]
        natural = sum(widths) + 3 * 12 * s
        if natural <= inner_r - inner_l or mag < 1.0:
            break
        mag *= 0.97
    spare = (inner_r - inner_l) - natural
    flex = [3, 3, 3, 4]
    row_h = 20 * s * mag
    row_top = top + (piece.height - row_h) / 2
    cx = inner_l
    styles = [(rung["distance"], 600), (rung["time"], 700), (rung["pace"], 400)]
    for i, (value, weight) in enumerate(styles):
        out.append(text(cx, mid_baseline(row_top, row_h, size), value, size, weight, T["on"]))
        cx += widths[i] + 12 * s + spare * flex[i] / sum(flex)
    role = CONFIDENCE_ROLE[rung["confidence"]]
    chip_h = (16 + 4) * s * mag * 0.8
    chip_top = row_top + (row_h - chip_h) / 2
    out.append(rect(cx, chip_top, chip_w, chip_h, T[role], chip_h / 2))
    out.append(text(cx + 8 * s * mag, mid_baseline(chip_top, chip_h, chip_size), rung["confidence_label"],
                    chip_size, 700, T[f"on_{role}"]))
    return "\n".join(out)


# --------------------------------------------------------------- headline

def headline_svg(W: int, H: int, ground: str, caption: dict, report: dict, first: float | None = None):
    """The left-aligned headline (Manrope 800) with its accent spans, the
    optional kicker above it and subline below, its first baseline at
    FIRST_BASELINE unless `first` moves it. Characters Manrope cannot draw
    come from the locale's fallback face (prepare() puts it on the caption as
    `font_fallback`). Returns (svg, text bottom)."""
    fb = caption.get("font_fallback")
    family = font_family(fb)
    k = W / 1080
    size = round(W * HEAD_W)
    track = -0.02 * size
    x = MARGIN * k
    max_w = W - 2 * x
    lines = caption["headline"]
    widest = max(text_width(line, size, 800, track, fb) for line in lines)
    if widest > max_w:
        size = math.floor(size * max_w / widest)
        track = -0.02 * size
        if size < W * HEAD_MIN_W:
            raise RenderError(f"{report['id']}: the headline only fits at {size} px "
                              f"({size / W:.3f} W, floor {HEAD_MIN_W} W); rewrite the line rather than shrink it")
    report["headline_px"] = size
    report["widest_line_px"] = round(max(text_width(line, size, 800, track, fb) for line in lines))
    colours = GROUND_TEXT[ground]
    if caption["accent"] and not colours["accent"]:
        raise RenderError(f"{report['id']}: a {ground} ground has no accent colour; drop the caption's accent")
    first = FIRST_BASELINE * k if first is None else first
    out, boxes = [], []
    if caption.get("kicker"):
        ks = round(W * KICKER_W)
        kb = first - size * KICKER_RISE
        out.append(text(x, kb, caption["kicker"], ks, 700, colours["kicker"], fallback=fb))
        boxes.append(("kicker", colours["kicker"], (x, kb - ks * 0.76, text_width(caption["kicker"], ks, 700, fallback=fb), ks)))
    step = size * LEAD
    for i, line in enumerate(lines):
        y = first + i * step
        spans, cursor = [], 0
        marks = sorted((line.find(a), a) for a in caption["accent"] if a in line)
        for at, accent in marks:
            if at < cursor:
                continue
            if at > cursor:
                spans.append((line[cursor:at], colours["headline"]))
            spans.append((accent, colours["accent"]))
            cursor = at + len(accent)
        if cursor < len(line):
            spans.append((line[cursor:], colours["headline"]))
        tspans, prefix = [], ""
        for chunk, colour in spans:
            cw = text_width(chunk, size, 800, track, fb)
            px = x + text_width(prefix, size, 800, track, fb) + (track if prefix else 0)
            boxes.append(("accent" if colour != colours["headline"] else "headline", colour,
                          (px, y - size * 0.74, cw, size * 0.98)))
            prefix += chunk
            tspans.append(f'<tspan fill="{colour}">{escape(chunk)}</tspan>')
        out.append(f'<text x="{f1(x)}" y="{f1(y)}" font-family="{family}" font-size="{size}" font-weight="800" '
                   f'letter-spacing="{track:.2f}" xml:space="preserve">{"".join(tspans)}</text>')
    bottom = first + (len(lines) - 1) * step + size * 0.24
    if caption.get("subline"):
        ss = round(W * SUBLINE_W)
        sb = bottom + 0.035 * W + ss
        out.append(text(x, sb, caption["subline"], ss, 500, colours["headline"], fallback=fb))
        boxes.append(("subline", colours["headline"], (x, sb - ss * 0.76, text_width(caption["subline"], ss, 500, fallback=fb), ss)))
        bottom = sb + ss * 0.3
    report["contrast"] = {}
    for name, colour, box in boxes:
        c = worst_contrast(ground, W, H, box, colour)
        report["contrast"][name] = min(c, report["contrast"].get(name, 99))
        if c < MIN_CONTRAST:
            raise RenderError(f"{report['id']}: the {name} is {c}:1 against its ground; it needs {MIN_CONTRAST}:1")
    return "\n".join(out), bottom, (len(lines) - 2) * step


# ------------------------------------------------------------------ panel

def compose(panel: dict, target: str, size: dict, caption: dict, captures: dict[str, Capture],
            numbers: Numbers, values: dict) -> tuple[str, dict]:
    kind = panel.get("kind", "cards")
    if kind == "opener":
        return compose_opener(panel, target, size, caption)
    if kind == "device":
        return compose_device(panel, target, size, caption, captures)
    if kind == "watch":
        return compose_watch(panel, target, size, caption, captures)
    if kind == "watches":
        return compose_watches(panel, target, size, caption, captures)
    if kind != "cards":
        raise RenderError(f"{panel['id']}: unknown panel kind {kind!r} (cards, device, watch, watches or opener)")
    W, H = size["width"], size["height"]
    k = W / 1080
    ground, T = panel["ground"], THEMES[panel["theme"]]
    report = {"id": panel["id"], "target": target}
    head, text_bottom, extra_lines = headline_svg(W, H, ground, caption, report)
    card_x = CARD_X * k
    card_w = W - 2 * card_x
    card_y = CARD_Y * k + max(0.0, extra_lines)
    if caption.get("subline"):
        card_y = max(card_y, text_bottom + 40 * k)
    max_h = H - card_y - CARD_BOTTOM * k
    pieces = build_stack(panel, target, captures, values, card_w, k)
    used = sum(p.height for p in pieces)
    card_h = min(max_h, used)
    if panel.get("valign") == "center" and card_h < max_h:
        card_y += (max_h - card_h) / 2
    fade = used > max_h or panel.get("fade") == "always"
    empty = H - CARD_BOTTOM * k - (card_y + card_h)
    report["card"] = [round(card_x), round(card_y), round(card_w), round(card_h)]
    if empty > MAX_EMPTY * k:
        report["empty_px_below_card"] = round(empty)

    clip_defs, inner, overlay = [], [], []
    y = card_y
    for i, p in enumerate(pieces):
        if isinstance(p, ImagePiece):
            cid = f"p{i}"
            clip_defs.append(f'<clipPath id="{cid}">{rect(card_x, y, card_w, p.height + 0.6, "#000")}</clipPath>')
            href = escape(p.capture.path.as_uri(), {'"': "&quot;"})
            inner.append(f'<g clip-path="url(#{cid})"><image x="{f1(card_x - p.x0 * p.scale)}" '
                         f'y="{f1(y - p.y0 * p.scale)}" width="{f1(p.capture.width * p.scale)}" '
                         f'height="{f1(p.capture.height * p.scale)}" preserveAspectRatio="none" '
                         f'xlink:href="{href}"/></g>')
            for d0, d1 in p.dims:
                inner.append(rect(card_x, y + (d0 - p.y0) * p.scale, card_w, (d1 - d0) * p.scale, T["bg"],
                                  0, f' fill-opacity="{DIM_OPACITY}"'))
        elif isinstance(p, LiftPiece):
            bx, by, bw, bh = p.box
            lx, lw, lh = card_x - OVERHANG * k, card_w + 2 * OVERHANG * k, bh * p.scale
            sx = card_x + bx * p.scale
            cid = f"p{i}"
            fill = p.fill or T["container"]
            clip_defs.append(f'<clipPath id="{cid}">{rect(sx, y, bw * p.scale, lh, "#000", p.radius)}</clipPath>')
            href = escape(p.capture.path.as_uri(), {'"': "&quot;"})
            overlay.append(f'<g filter="url(#lift)">{rect(lx, y, lw, lh, fill, p.radius)}</g>')
            overlay.append(f'<g clip-path="url(#{cid})"><image x="{f1(card_x)}" y="{f1(y - by * p.scale)}" '
                           f'width="{f1(p.capture.width * p.scale)}" height="{f1(p.capture.height * p.scale)}" '
                           f'preserveAspectRatio="none" xlink:href="{href}"/></g>')
        elif isinstance(p, CalloutPiece):
            cx, cw = card_x - OVERHANG * k, card_w + 2 * OVERHANG * k
            top = y + p.margin
            mag = panel["callout"]["scale"]
            if p.kind == "split":
                overlay.append(split_callout(p, top, cx, cw, mag, numbers, T))
            else:
                fill = p.fill or T["bg"]
                overlay.append(predictor_callout(p, top, cx, cw, mag, numbers, T, fill))
            y += p.height + 2 * p.margin
            continue
        y += p.height

    rad = CARD_RADIUS * k
    edge = CARD_EDGE[ground]
    stroke = f' stroke="{edge[0]}" stroke-opacity="{edge[1]}" stroke-width="{f1(2 * k)}"' if edge else ""
    card = [f'<clipPath id="card">{rect(card_x, card_y, card_w, card_h, "#000", rad)}</clipPath>',
            f'<g filter="url(#lift)">{rect(card_x, card_y, card_w, card_h, T["bg"], rad, stroke)}</g>',
            f'<g clip-path="url(#card)">{"".join(inner)}']
    if fade:
        fh = FADE * k
        card.append(f'<linearGradient id="fade" x1="0" y1="{f1(card_y + card_h - fh)}" x2="0" '
                    f'y2="{f1(card_y + card_h)}" gradientUnits="userSpaceOnUse">'
                    f'<stop offset="0" stop-color="{T["bg"]}" stop-opacity="0"/>'
                    f'<stop offset="0.85" stop-color="{T["bg"]}" stop-opacity="1"/></linearGradient>')
        card.append(rect(card_x, card_y + card_h - fh, card_w, fh, "url(#fade)"))
    card.append("</g>")
    if edge:
        card.append(rect(card_x, card_y, card_w, card_h, "none", rad, stroke))

    body = "\n".join(card) + "\n" + "\n".join(overlay) + "\n" + head
    return _svg_doc(W, H, ground, "".join(clip_defs), body), report


def _svg_doc(W: int, H: int, ground: str, defs: str, body: str) -> str:
    return (f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
            f'width="{W}" height="{H}" viewBox="0 0 {W} {H}">\n'
            f'<defs>{ground_defs(ground, W, H)}{defs}</defs>\n'
            f'{rect(0, 0, W, H, "url(#g1)")}{rect(0, 0, W, H, "url(#g2)")}\n{body}\n</svg>\n')


def load_frame() -> dict:
    """The phone frame's size and its screen rect, read from the source SVG,
    with the exported PNG checked against it."""
    if not FRAME_PNG.is_file():
        raise RenderError(f"{FRAME_PNG.name} is missing; run gen-device-frame.sh")
    root = ET.parse(FRAME_SVG).getroot()
    fw, fh = float(root.get("width")), float(root.get("height"))
    screen = next((e for e in root.iter() if e.get("id") == "screen"), None)
    if screen is None or not screen.tag.endswith("rect"):
        raise RenderError(f"{FRAME_SVG.name} has no <rect id=\"screen\">")
    sx, sy, sw, sh = (float(screen.get(a)) for a in ("x", "y", "width", "height"))
    pw, ph, _, colour = png_header(FRAME_PNG)
    if colour != 6 or abs(pw / ph - fw / fh) > 0.001:
        raise RenderError(f"{FRAME_PNG.name} ({pw}x{ph}, colour type {colour}) does not match "
                          f"{FRAME_SVG.name} ({fw:g}x{fh:g}, RGBA); run gen-device-frame.sh")
    # The body's corners are concentric with the screen's.
    rx = float(screen.get("rx", 0))
    return {"width": fw, "height": fh, "screen": (sx, sy, sw, sh), "screen_rx": rx, "body_rx": rx + sx}


def _phone(panel: dict, target: str, captures: dict[str, Capture], top: float, room: float,
           max_w: float, x: float | None, W: int, T: dict, report: dict):
    """The phone frame with one capture whole-width in its screen, scrolled
    to `from` when given, as tall as `room` allows and no wider than `max_w`,
    centred unless `x` is given. Returns (defs, body, (x, top, w, h))."""
    screen_cfg = panel["screen"]
    if "capture" not in screen_cfg:
        screen_cfg = screen_cfg.get(target, screen_cfg.get("default"))
    cap = captures.get(screen_cfg["capture"])
    if cap is None:
        raise RenderError(f"{panel['id']}: no capture {screen_cfg['capture']!r} in bounds.json")
    if cap.theme != panel["theme"]:
        raise RenderError(f"{panel['id']}: capture {cap.name!r} is {cap.theme}, the panel needs {panel['theme']}")
    frame = load_frame()
    f = min(room / frame["height"], max_w / frame["width"])
    dw, dh = frame["width"] * f, frame["height"] * f
    dx = (W - dw) / 2 if x is None else x
    sx, sy, sw, sh = (v * f for v in frame["screen"])
    sx, sy = dx + sx, top + sy
    scale = sw / cap.width
    window = sh / scale  # capture px the screen shows
    y0 = 0.0
    if screen_cfg.get("from"):
        sec = cap.section(screen_cfg["from"])
        if sec is None:
            raise RenderError(f"{panel['id']}: capture {cap.name!r} has no section {screen_cfg['from']!r}")
        y0 = sec[1] - screen_cfg.get("pad_top_dp", 0) * cap.dpr
    y0 = min(max(0.0, y0), max(0.0, cap.height - window))
    for fname, box in cap.forbidden.items():
        if box[1] < y0 + window - 0.5 and box[1] + box[3] > y0 + 0.5:
            raise RenderError(f"{panel['id']}: the screen of {cap.name!r} shows {fname}; scroll past it "
                              f"(`from`), never hide it in the app (spec, demo data item 2)")
    report["screen_from_px"] = round(y0)
    href = escape(cap.path.as_uri(), {'"': "&quot;"})
    frame_href = escape(FRAME_PNG.as_uri(), {'"': "&quot;"})
    defs = f'<clipPath id="screen">{rect(sx, sy, sw, sh, "#000", frame["screen_rx"] * f)}</clipPath>'
    body = "\n".join([
        # The lift is cast by a solid body, so no shadow falls inside the screen.
        f'<g filter="url(#lift)">{rect(dx, top, dw, dh, "#1A1722", frame["body_rx"] * f)}</g>',
        rect(sx, sy, sw, sh, T["bg"], frame["screen_rx"] * f),
        f'<g clip-path="url(#screen)"><image x="{f1(sx)}" y="{f1(sy - y0 * scale)}" '
        f'width="{f1(sw)}" height="{f1(cap.height * scale)}" preserveAspectRatio="none" xlink:href="{href}"/></g>',
        f'<image x="{f1(dx)}" y="{f1(top)}" width="{f1(dw)}" height="{f1(dh)}" preserveAspectRatio="none" '
        f'xlink:href="{frame_href}"/>'])
    return defs, body, (dx, top, dw, dh)


def _frame_top(caption: dict, text_bottom: float, extra_lines: float, k: float) -> float:
    top = CARD_Y * k + max(0.0, extra_lines)
    if caption.get("subline"):
        top = max(top, text_bottom + 40 * k)
    return top


def compose_device(panel: dict, target: str, size: dict, caption: dict, captures: dict[str, Capture]):
    """The headline over one capture shown whole-width in the phone frame,
    scrolled to `from` when given, the frame as tall as the room under the
    headline allows and no wider than DEVICE_MAX_W."""
    W, H = size["width"], size["height"]
    k = W / 1080
    ground, T = panel["ground"], THEMES[panel["theme"]]
    report = {"id": panel["id"], "target": target}
    head, text_bottom, extra_lines = headline_svg(W, H, ground, caption, report)
    top = _frame_top(caption, text_bottom, extra_lines, k)
    room = H - top - CARD_BOTTOM * k
    defs, phone, box = _phone(panel, target, captures, top, room, DEVICE_MAX_W * W, None, W, T, report)
    report["device"] = [round(v) for v in box]
    return _svg_doc(W, H, ground, defs, phone + "\n" + head), report


def load_watch_frame(shape: str) -> dict:
    """A watch frame's size, its screen and its case (circle or rect), read
    from watch/watch-frame-<shape>.svg, with the PNG export checked against it."""
    if shape not in WATCH_SHAPES:
        raise RenderError(f"unknown watch frame {shape!r} ({', '.join(WATCH_SHAPES)})")
    svg, png = WATCH_DIR / f"watch-frame-{shape}.svg", WATCH_DIR / f"watch-frame-{shape}.png"
    if not png.is_file():
        raise RenderError(f"{png.name} is missing; run watch/gen-watch-frames.sh")
    root = ET.parse(svg).getroot()
    fw, fh = float(root.get("width")), float(root.get("height"))
    out = {"width": fw, "height": fh, "shape": shape, "png": png}
    for key in ("screen", "case"):
        el = next((e for e in root.iter() if e.get("id") == key), None)
        if el is None:
            raise RenderError(f"{svg.name} has no element with id=\"{key}\"")
        if shape == "round":
            if not el.tag.endswith("circle"):
                raise RenderError(f"{svg.name}: #{key} should be a <circle>")
            cx, cy, r = (float(el.get(a)) for a in ("cx", "cy", "r"))
            out[key], out[f"{key}_rx"] = (cx - r, cy - r, 2 * r, 2 * r), r
        else:
            if not el.tag.endswith("rect"):
                raise RenderError(f"{svg.name}: #{key} should be a <rect>")
            out[key] = tuple(float(el.get(a)) for a in ("x", "y", "width", "height"))
            out[f"{key}_rx"] = float(el.get("rx", 0))
    pw, ph, _, colour = png_header(png)
    if colour != 6 or abs(pw / ph - fw / fh) > 0.001:
        raise RenderError(f"{png.name} ({pw}x{ph}, colour type {colour}) does not match "
                          f"{svg.name} ({fw:g}x{fh:g}, RGBA); run watch/gen-watch-frames.sh")
    return out


def watch_screen(panel_id: str, target: str, spec: dict, captures: dict[str, Capture]) -> tuple[str, Path, int, int]:
    """The watch frame shape and the screen image one watch entry names: a
    committed Wear OS render (`file`, under assets/store) or the watchOS
    simulator capture (`capture`, from the target's captures)."""
    shape = spec.get("frame")
    if "file" in spec:
        path = (HERE / spec["file"]).resolve()
        if not path.is_file():
            raise RenderError(f"{panel_id}: {spec['file']} is missing; run wear/gen-wear-screenshots.sh")
        w, h, _, _ = png_header(path)
    elif "capture" in spec:
        cap = captures.get(spec["capture"])
        if cap is None:
            raise RenderError(f"{panel_id}: no capture {spec['capture']!r} for {target}; the watchOS "
                              f"capture (watch/capture-watchos.sh) writes it with watch.json")
        path, w, h = cap.path, cap.width, cap.height
    else:
        raise RenderError(f"{panel_id}: the {target} watch screen needs `file` or `capture`")
    if shape == "round" and w != h:
        raise RenderError(f"{panel_id}: {path.name} is {w}x{h}; a round watch screen needs a square")
    return shape, path, w, h


def _watch(frame: dict, f: float, wx: float, wy: float, image: Path, iw: int, ih: int, clip_id: str):
    """One framed watch at (wx, wy), its frame scaled by f: the case casting
    the lift, the screen image scaled to cover the frame's screen, centred
    and clipped to it, and the frame over it. Returns (defs, body)."""
    sx, sy, sw, sh = frame["screen"]
    sx, sy, sw, sh = wx + sx * f, wy + sy * f, sw * f, sh * f
    cx, cy, cw, ch = frame["case"]
    cx, cy, cw, ch = wx + cx * f, wy + cy * f, cw * f, ch * f
    scale = max(sw / iw, sh / ih)
    ix, iy = sx + (sw - iw * scale) / 2, sy + (sh - ih * scale) / 2
    if frame["shape"] == "round":
        body_shape = f'<circle cx="{f1(cx + cw / 2)}" cy="{f1(cy + ch / 2)}" r="{f1(cw / 2)}" fill="#1A1722"/>'
        clip = f'<circle cx="{f1(sx + sw / 2)}" cy="{f1(sy + sh / 2)}" r="{f1(sw / 2)}"/>'
    else:
        body_shape = rect(cx, cy, cw, ch, "#1A1722", frame["case_rx"] * f)
        clip = rect(sx, sy, sw, sh, "#000", frame["screen_rx"] * f)
    href = escape(image.as_uri(), {'"': "&quot;"})
    frame_href = escape(frame["png"].as_uri(), {'"': "&quot;"})
    body = "\n".join([
        f'<g filter="url(#lift)">{body_shape}</g>',
        f'<g clip-path="url(#{clip_id})">{rect(sx, sy, sw, sh, "#000000")}'
        f'<image x="{f1(ix)}" y="{f1(iy)}" width="{f1(iw * scale)}" height="{f1(ih * scale)}" '
        f'preserveAspectRatio="none" xlink:href="{href}"/></g>',
        f'<image x="{f1(wx)}" y="{f1(wy)}" width="{f1(frame["width"] * f)}" height="{f1(frame["height"] * f)}" '
        f'preserveAspectRatio="none" xlink:href="{frame_href}"/>'])
    return f'<clipPath id="{clip_id}">{clip}</clipPath>', body


def compose_watch(panel: dict, target: str, size: dict, caption: dict, captures: dict[str, Capture]):
    """The headline over the phone (left, on the headline margin, as the
    device panel frames it) and a watch overlapping its lower right, the
    watch's screen scaled to cover its frame's screen and centred."""
    W, H = size["width"], size["height"]
    k = W / 1080
    ground, T = panel["ground"], THEMES[panel["theme"]]
    report = {"id": panel["id"], "target": target}
    head, text_bottom, extra_lines = headline_svg(W, H, ground, caption, report)
    top = _frame_top(caption, text_bottom, extra_lines, k)
    room = H - top - CARD_BOTTOM * k
    defs, phone, (px, py, pw, ph) = _phone(panel, target, captures, top, room, WATCH_PHONE_MAX_W * W,
                                           MARGIN * k, W, T, report)
    spec = panel.get("watch", {}).get(target)
    if spec is None:
        raise RenderError(f"{panel['id']}: no watch screen for {target} (panels.json `watch`)")
    shape, image, iw, ih = watch_screen(panel["id"], target, spec, captures)
    frame = load_watch_frame(shape)
    f = WATCH_W * W / frame["width"]
    ww, wh = frame["width"] * f, frame["height"] * f
    wx = W - MARGIN * k - ww
    wy = py + ph - WATCH_DROP * ph - wh
    if wx > px + pw or wy + wh < py:
        raise RenderError(f"{panel['id']}: the watch does not overlap the phone at {target}")
    report["device"] = [round(px), round(py), round(pw), round(ph)]
    report["watch"] = [round(wx), round(wy), round(ww), round(wh)]
    report["watch_frame"] = shape
    watch_defs, watch = _watch(frame, f, wx, wy, image, iw, ih, "watch-screen")
    return _svg_doc(W, H, ground, defs + watch_defs, "\n".join([phone, watch, head])), report


def compose_watches(panel: dict, target: str, size: dict, caption: dict, captures: dict[str, Capture]):
    """The headline over three round watches and no phone: the first of
    panels.json's `watches` large on the headline margin, the other two
    smaller on the right margin above and below its centre, drawn first so
    the large one's case sits over the edge of theirs. The group is centred
    in the room under the headline."""
    W, H = size["width"], size["height"]
    k = W / 1080
    ground = panel["ground"]
    report = {"id": panel["id"], "target": target}
    head, text_bottom, extra_lines = headline_svg(W, H, ground, caption, report)
    top = _frame_top(caption, text_bottom, extra_lines, k)
    room = H - top - CARD_BOTTOM * k
    specs = panel.get("watches", {}).get(target)
    if specs is None:
        raise RenderError(f"{panel['id']}: no watch screens for {target} (panels.json `watches`)")
    if len(specs) != 3:
        raise RenderError(f"{panel['id']}: {target} lists {len(specs)} watch screens; the panel takes three, "
                          f"the large one first")
    watches = []
    for spec, share in zip(specs, (WATCHES_HERO_W, WATCHES_SIDE_W, WATCHES_SIDE_W)):
        shape, image, iw, ih = watch_screen(panel["id"], target, spec, captures)
        frame = load_watch_frame(shape)
        if shape != "round":
            raise RenderError(f"{panel['id']}: the watches panel fits round cases together; "
                              f"{image.name} is in a {shape} frame")
        f = share * W / frame["width"]
        cx, cy, cw, ch = frame["case"]
        watches.append({"frame": frame, "f": f, "image": (image, iw, ih), "w": frame["width"] * f,
                        "h": frame["height"] * f, "cx": (cx + cw / 2) * f, "cy": (cy + ch / 2) * f,
                        "r": cw / 2 * f})
    hero, sides = watches[0], watches[1:]
    hero["x"] = MARGIN * k
    for side in sides:
        side["x"] = W - MARGIN * k - side["w"]
    # The side cases meet the large one where their centres are this far
    # apart; never closer to each other than their own frames allow.
    reach = hero["r"] + sides[0]["r"] - WATCHES_TUCK * k
    dx = sides[0]["x"] + sides[0]["cx"] - (hero["x"] + hero["cx"])
    dy = max(math.sqrt(max(0.0, reach * reach - dx * dx)), (sides[0]["h"] - sides[0]["cy"] + sides[1]["cy"]) / 2)
    hero["y"] = -hero["cy"]
    sides[0]["y"] = -dy - sides[0]["cy"]
    sides[1]["y"] = dy - sides[1]["cy"]
    first = min(w["y"] for w in watches)
    height = max(w["y"] + w["h"] for w in watches) - first
    if height > room:
        raise RenderError(f"{panel['id']}: the three watches need {round(height)} px under the headline and "
                          f"{target} has {round(room)}; shorten the caption")
    shift = top + (room - height) / 2 - first
    defs, body = "", []
    for i in (1, 2, 0):
        w = watches[i]
        w["y"] += shift
        d, b = _watch(w["frame"], w["f"], w["x"], w["y"], *w["image"], f"watch-screen-{i}")
        defs += d
        body.append(b)
    report["watches"] = [[round(w[key]) for key in ("x", "y", "w", "h")] for w in watches]
    return _svg_doc(W, H, ground, defs, "\n".join(body + [head])), report


def mark_path() -> str:
    """The mark's path data, read from the app icon so the two never drift."""
    root = ET.parse(ICON_SVG).getroot()
    paths = [e for e in root.iter() if e.tag.endswith("path")]
    if len(paths) != 1:
        raise RenderError(f"{ICON_SVG} should hold exactly one path, the mark")
    return paths[0].get("d")


def compose_opener(panel: dict, target: str, size: dict, caption: dict):
    """Panel one: the brand ground, the mark and wordmark, and the headline
    below them, left-aligned at the headline margin as one block a little
    above centre. No capture."""
    W, H = size["width"], size["height"]
    k = W / 1080
    ground = panel["ground"]
    colour = GROUND_TEXT[ground]["headline"]
    report = {"id": panel["id"], "target": target}
    x = MARGIN * k
    mark_h = MARK_H * W
    s = mark_h / MARK_BOX[3]
    size_px = round(W * HEAD_W)
    lines = len(caption["headline"])
    block = mark_h + OPENER_GAP * W + size_px * (0.74 + (lines - 1) * LEAD + 0.24)
    mark_top = (H - block) / 2 - OPENER_LIFT * H
    head, _, _ = headline_svg(W, H, ground, caption, report,
                              first=mark_top + mark_h + OPENER_GAP * W + 0.74 * size_px)
    ws = round(WORDMARK_H * mark_h)
    track = -0.02 * ws
    wx = x + MARK_BOX[2] * s + 0.15 * mark_h
    ww = text_width(WORDMARK, ws, 800, track)
    if wx + ww > W - x:
        raise RenderError(f"{panel['id']}: the wordmark runs past the margin")
    wb = mid_baseline(mark_top, mark_h, ws)
    for name, box in (("mark", (x, mark_top, MARK_BOX[2] * s, mark_h)), ("wordmark", (wx, wb - ws * 0.76, ww, ws))):
        c = worst_contrast(ground, W, H, box, colour)
        report["contrast"][name] = c
        if c < MIN_CONTRAST:
            raise RenderError(f"{panel['id']}: the {name} is {c}:1 against its ground; it needs {MIN_CONTRAST}:1")
    report["mark"] = [round(x), round(mark_top), round(MARK_BOX[2] * s), round(mark_h)]
    body = "\n".join([
        f'<g fill="{colour}" fill-rule="evenodd" transform="translate({f1(x)} {f1(mark_top)}) scale({s:.4f}) '
        f'translate({-MARK_BOX[0]:g} {-MARK_BOX[1]:g})"><path d="{escape(mark_path())}"/></g>',
        f'<text x="{f1(wx)}" y="{f1(wb)}" font-family="Manrope" font-size="{ws}" font-weight="800" '
        f'letter-spacing="{track:.2f}" fill="{colour}">{WORDMARK}</text>',
        head])
    return _svg_doc(W, H, ground, "", body), report


# --------------------------------------------------------------- the run

def load_config() -> dict:
    return json.loads((HERE / "panels.json").read_text())


def panel_sets(config: dict, targets: list[str]):
    """(target, output dir name, [panel, ...]) for the listing and each variant."""
    by_id = {p["id"]: p for p in config["panels"] + config.get("alternates", [])}
    for target in targets:
        listing = [p for p in config["panels"] if target in p.get("targets", [target])]
        limit = config["targets"][target].get("max_panels")
        if limit is not None and len(listing) > limit:
            raise RenderError(f"{target} takes at most {limit} screenshots and panels.json lists "
                              f"{len(listing)} for it; limit a panel with \"targets\"")
        yield target, target, listing
        for variant in config.get("variants", []):
            if target in variant["targets"]:
                missing = sorted(set(variant["replace"]) - {p["id"] for p in listing})
                if missing:
                    raise RenderError(f"variant {variant['name']} replaces {', '.join(missing)}, which "
                                      f"{target}'s listing doesn't hold, so the variant would render "
                                      f"the listing unchanged")
                swapped = [by_id[variant["replace"].get(p["id"], p["id"])] for p in listing]
                yield target, f"{target}-{variant['name']}", swapped


def prepare(config: dict, captions: dict, numbers: Numbers, target: str, panels: list[dict],
            locale: str | None = None):
    """Resolve and check every caption of a panel set before anything renders.
    A locale panels.json's locale_fonts names draws what Manrope cannot in
    that fallback face; every other locale is Manrope only."""
    problems = []
    fallback = config.get("locale_fonts", {}).get(locale)
    face = f"Manrope or {fallback}" if fallback else "Manrope"
    values = numbers.placeholders()
    resolved = {}
    for panel in panels:
        for claim in panel.get("claims", []) + config.get("claims", []):
            reason = numbers.check(claim)
            if reason:
                problems.append(f"{panel['id']} ({target}): {reason}")
        caption = captions.get(panel["id"])
        if caption is None:
            problems.append(f"no caption for panel {panel['id']!r}")
            continue
        try:
            resolved[panel["id"]] = resolve_caption(panel["id"], caption, panel.get("numbers", []), values)
        except DataError as e:
            problems.append(str(e))
            continue
        out = resolved[panel["id"]]
        if fallback:
            out["font_fallback"] = fallback
        for t, weight in [(line, 800) for line in out["headline"]] + [(out.get("kicker"), 700),
                                                                     (out.get("subline"), 500)]:
            missing = missing_glyphs(t or "", weight, fallback)
            if missing:
                problems.append(f"{panel['id']}: {face} has no glyph for {''.join(missing)!r} in {t!r}")
    return resolved, values, problems


def default_locales(config: dict) -> list[str]:
    """Every captions/<locale>.json except the deferred ones, which are kept
    and linted (test_render_panels.py) but not rendered until the font can
    draw them. A deferred locale passed with --locale still runs, and fails on
    the glyph check."""
    deferred = config.get("deferred_locales", {})
    for locale, reason in sorted(deferred.items()):
        print(f"note: not rendering {locale}: {reason}", file=sys.stderr)
    return sorted(p.stem for p in (HERE / "captions").glob("*.json") if p.stem not in deferred)


def inkscape(svg: Path, png: Path, size: dict):
    subprocess.run(
        ["inkscape", str(svg), "--export-type=png", f"--export-filename={png}",
         f"--export-width={size['width']}", f"--export-height={size['height']}",
         "--export-background=#000000", "--export-background-opacity=1", "--export-png-color-mode=RGB_8"],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    w, h, depth, colour = png_header(png)
    if (w, h) != (size["width"], size["height"]) or depth != 8 or colour != 2:
        raise RenderError(f"{png} is {w}x{h}, bit depth {depth}, colour type {colour}; "
                          f"expected {size['width']}x{size['height']} 8-bit RGB (type 2)")


def parse_captures(items: list[str]) -> dict[str, Path]:
    out = {}
    for item in items:
        target, sep, path = item.partition("=")
        if not sep:
            raise RenderError(f"--captures takes TARGET=DIR, got {item!r}")
        out[target] = Path(path)
    return out


def resolve_dirs(config: dict, given: dict[str, Path], targets: list[str], fallback_ok: bool) -> dict[str, Path]:
    dirs = {}
    for target in targets:
        if target in given:
            dirs[target] = given[target]
            continue
        source = config["targets"][target].get("fallback_from")
        if fallback_ok and source and source in given:
            print(f"::warning::{target} is rendered from the {source} captures (--appstore-from-android). "
                  f"Those are {config['targets'][source]['platform']} screens; do not upload this set "
                  f"to App Store Connect.", file=sys.stderr)
            dirs[target] = given[source]
            continue
        raise RenderError(f"no captures for {target} ({config['targets'][target]['platform']}): pass "
                          f"--captures {target}=DIR" + (" or, during the transition only, --appstore-from-android"
                                                         if source else ""))
    return dirs


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--captures", action="append", default=[], metavar="TARGET=DIR",
                    help="a target's capture directory (PNGs, bounds.json, numbers.json)")
    ap.add_argument("--out", required=True, type=Path, help="directory to write panels into")
    ap.add_argument("--locale", action="append",
                    help="only these locales (default: every captions/*.json but panels.json's deferred_locales)")
    ap.add_argument("--target", action="append", help="only these targets (default: all)")
    ap.add_argument("--appstore-from-android", action="store_true",
                    help="transition only: render appstore-6.9 from the play-phone captures, with a warning")
    ap.add_argument("--keep-svg", action="store_true", help="keep each panel's SVG beside its PNG")
    args = ap.parse_args(argv)

    config = load_config()
    targets = args.target or list(config["targets"])
    locales = args.locale or default_locales(config)
    try:
        unknown = [t for t in targets if t not in config["targets"]]
        if unknown:
            raise RenderError(f"unknown target(s) {unknown}")
        dirs = resolve_dirs(config, parse_captures(args.captures), targets, args.appstore_from_android)
        loaded = {t: load_capture_dir(d) for t, d in dirs.items()}
    except RenderError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    if shutil.which("inkscape") is None:
        print("error: 'inkscape' not on PATH", file=sys.stderr)
        return 1

    jobs, problems = [], []
    for locale in locales:
        source = HERE / "captions" / f"{locale}.json"
        if not source.is_file():
            problems.append(f"no captions for locale {locale!r} ({source})")
            continue
        captions = json.loads(source.read_text())
        for target, out_name, panels in panel_sets(config, targets):
            captures, numbers = loaded[target]
            resolved, values, found = prepare(config, captions, numbers, target, panels, locale)
            problems += [f"{locale}: {p}" for p in found]
            for index, panel in enumerate(panels, start=1):
                if panel["id"] in resolved:
                    jobs.append((locale, target, out_name, index, panel, resolved[panel["id"]], values))
    svgs = []
    for locale, target, out_name, index, panel, caption, values in jobs:
        captures, numbers = loaded[target]
        try:
            svg, report = compose(panel, target, config["targets"][target], caption, captures, numbers, values)
        except RenderError as e:
            problems.append(f"{locale}/{out_name}: {e}")
            continue
        svgs.append((locale, target, out_name, index, panel, svg, report))
    if problems:
        for p in dict.fromkeys(problems):
            print(f"error: {p}", file=sys.stderr)
        return 1

    reports = []
    try:
        with tempfile.TemporaryDirectory() as work:
            for locale, target, out_name, index, panel, svg, report in svgs:
                dest = args.out / locale / out_name
                dest.mkdir(parents=True, exist_ok=True)
                stem = f"{index:02d}-{panel['id']}"
                svg_path = (dest if args.keep_svg else Path(work)) / f"{stem}.svg"
                svg_path.write_text(svg)
                png = dest / f"{stem}.png"
                inkscape(svg_path, png, config["targets"][target])
                report["file"] = str(png.relative_to(args.out))
                reports.append(report)
                note = f" ({report['empty_px_below_card']} px of bare ground under the card)" \
                    if "empty_px_below_card" in report else ""
                print(f"wrote {png}{note}")
    except RenderError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    (args.out / "report.json").write_text(json.dumps(reports, indent=1) + "\n")
    print(f"{len(reports)} panels")
    return 0


if __name__ == "__main__":
    sys.exit(main())
