#!/usr/bin/env python3
"""Regenerate the Japanese fallback face the store panels draw `ja` captions in.

Manrope has no Japanese glyphs, and the apps ship no Japanese face of their
own (Flutter and the web fall back to the system's), so the panel renderer
(assets/store/render_panels.py) carries one: Noto Sans CJK JP (SIL OFL 1.1),
instanced at the three weights the captions use (500 subline, 700 kicker,
800 headline) and subset to kana, CJK punctuation, full-width forms and the
kanji captions/ja.json uses. Each weight is a ~55-60 KB static OTF in
assets/store/fonts, renamed "Noto Sans JP Panels" because a subset is a
modified version (decisions § 2649).

The source is the Noto Sans CJK 2.004 variable collection
(NotoSansCJK-VF.ttc, upstream notofonts/noto-cjk, Fedora package
google-noto-sans-cjk-vf-fonts); its SHA-256 is pinned below so a different
build fails instead of silently changing the panels. A new kanji in
captions/ja.json fails render_panels.py's glyph check until this is rerun.

Requires fontTools:  python3 -m pip install fonttools
Run from anywhere:   python3 assets/fonts/gen-noto-jp-panels.py [--source PATH]
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTCollection
from fontTools.varLib import instancer

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
CAPTIONS = REPO / "assets" / "store" / "captions" / "ja.json"
OUT = REPO / "assets" / "store" / "fonts"
SOURCE = Path("/usr/share/fonts/google-noto-sans-cjk-vf-fonts/NotoSansCJK-VF.ttc")
SOURCE_SHA256 = "d3d8256cdec8dbcb3552284bc6b20c734dd60c2ee9df83b5758e34807c4bac32"
JP_INDEX = 0  # the collection's "Noto Sans CJK JP" member
FAMILY = "Noto Sans JP Panels"
WEIGHTS = {500: "Medium", 700: "Bold", 800: "ExtraBold"}
# Ideographic space and CJK punctuation, hiragana, katakana, full-width forms.
RANGES = [(0x3000, 0x303F), (0x3041, 0x309F), (0x30A0, 0x30FF), (0xFF01, 0xFF60)]
PLACEHOLDER = re.compile(r"\{[a-z_.]+\}")


def caption_chars() -> set[int]:
    def strings(v):
        if isinstance(v, str):
            yield v
        elif isinstance(v, list):
            for x in v:
                yield from strings(x)
        elif isinstance(v, dict):
            for x in v.values():
                yield from strings(x)

    text = "".join(PLACEHOLDER.sub("", s) for s in strings(json.loads(CAPTIONS.read_text())))
    return {ord(ch) for ch in text if ord(ch) > 0x7F}


def rename(font, style: str, weight: int) -> None:
    name = font["name"]
    ps = f"NotoSansJPPanels-{style}"
    for nid in (1, 2, 3, 4, 6, 16, 17, 21, 22, 25):
        name.removeNames(nameID=nid)
    for nid, value in {1: FAMILY, 2: "Regular", 3: f"{ps};subset", 4: f"{FAMILY} {style}", 6: ps,
                       16: FAMILY, 17: style}.items():
        name.setName(value, nid, 3, 1, 0x409)
    font["OS/2"].usWeightClass = weight
    font["OS/2"].fsSelection = (font["OS/2"].fsSelection & ~0b1100001) | 0b1000000  # REGULAR only
    font["head"].macStyle = 0


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--source", type=Path, default=SOURCE, help="NotoSansCJK-VF.ttc (Noto Sans CJK 2.004)")
    args = ap.parse_args()
    digest = hashlib.sha256(args.source.read_bytes()).hexdigest()
    if digest != SOURCE_SHA256:
        raise SystemExit(f"{args.source}: SHA-256 {digest}, expected {SOURCE_SHA256} (Noto Sans CJK 2.004 VF)")
    unicodes = caption_chars()
    for lo, hi in RANGES:
        unicodes.update(range(lo, hi + 1))
    OUT.mkdir(parents=True, exist_ok=True)
    licence = (HERE / "noto-cjk" / "OFL.txt").read_bytes()
    (OUT / "OFL.txt").write_bytes(licence)
    for weight, style in WEIGHTS.items():
        # Subset the variable master first: instancing all 65k glyphs takes
        # minutes, instancing a few hundred takes seconds.
        font = TTCollection(args.source).fonts[JP_INDEX]
        options = subset.Options()
        options.layout_features = ["kern", "palt", "halt", "locl", "ccmp"]
        options.name_IDs = [0, 1, 2, 3, 4, 5, 6, 13, 14, 16, 17]
        options.drop_tables += ["vhea", "vmtx", "VORG", "VVAR", "BASE", "DSIG"]
        sub = subset.Subsetter(options)
        sub.populate(unicodes=sorted(unicodes))
        sub.subset(font)
        font = instancer.instantiateVariableFont(font, {"wght": weight}, downgradeCFF2=True)
        if "STAT" in font:
            del font["STAT"]
        rename(font, style, weight)
        path = OUT / f"NotoSansJPPanels-{style}.otf"
        font.save(path)
        print(f"wrote {path.relative_to(REPO)} ({path.stat().st_size // 1024} KB, {len(unicodes)} code points)")


if __name__ == "__main__":
    main()
