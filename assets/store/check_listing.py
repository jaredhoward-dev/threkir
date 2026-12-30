#!/usr/bin/env python3
"""Check the store listing text (listing/<locale>.json) against each store's limits.

  python3 assets/store/check_listing.py                  # check every locale; exit 1 on a problem
  python3 assets/store/check_listing.py --show de play.full_description   # print one field to paste

The App Store and Play listing text lives in listing/<locale>.json so it can be
reviewed and diffed (#1461); the owner pastes it into App Store Connect and
Play Console by hand. This check fails on any field over its store's limit, a
locale missing from the shipped set, and the wording rules below.

Limits, as the stores' own help pages give them (read 2026-11-30):

- App Store Connect Help, "App information"
  (developer.apple.com/help/app-store-connect/reference/app-information/app-information):
  name 2 to 30 characters; subtitle at most 30 characters.
- App Store Connect Help, "Platform version information"
  (developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information):
  promotional text 170 characters; description 4,000 characters; keywords
  100 *bytes* (so a Japanese keyword list holds about a third as many
  characters), each keyword more than two characters, no other app's or
  company's name, and no need to repeat the app name, which is searchable
  already.
- Play Console Help, "Create and set up your app"
  (support.google.com/googleplay/android-developer/answer/9859152): app name
  30, short description 80, full description 4,000 characters, the same for
  full-width and half-width characters.
- Play metadata policy (support.google.com/googleplay/android-developer/answer/9898842):
  no emoji, ALL CAPS, rank or performance claims, price or promotion, or
  Play-programme words ("New") in the title; no misleading or repetitive
  keywords anywhere.
- Wear OS app quality, "Play listing description"
  (developer.android.com/docs/quality-guidelines/wear-app-quality): a listing
  whose app ships a tile or a complication must say so. Play rejected the Wear
  release on 2026-12-06 for a description that named neither, so the Play
  description must name each one the Wear manifest declares.
- App Review Guidelines 2.3.7 (no pricing or other apps' names in the name,
  subtitle or keywords) and 2.3.10 (no other mobile platform in the metadata).

The paragraph that says what Pro adds names the race plan before the coach,
in every locale (#1753): the plan that adjusts itself is what Pro is sold on.

The short fields (name, subtitle, keywords, Play title and short description)
also pass the screenshot captions' store-rule lint (store_numbers.py), the
same rules the renderer holds every caption to.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from store_numbers import store_rule_problems  # noqa: E402

# en plus the six locales the apps ship (the mobile ARBs and the web catalogues).
SHIPPED_LOCALES = ["en", "de", "fr", "es", "ja", "pt-PT", "pt-BR"]
BRAND = "threkir"

# (store, field): (max length, unit). A list field is its paragraphs joined by
# a blank line, which is how it is pasted.
LIMITS = {
    ("app_store", "name"): (30, "chars"),
    ("app_store", "subtitle"): (30, "chars"),
    ("app_store", "keywords"): (100, "bytes"),
    ("app_store", "promotional_text"): (170, "chars"),
    ("app_store", "description"): (4000, "chars"),
    ("play", "title"): (30, "chars"),
    ("play", "short_description"): (80, "chars"),
    ("play", "full_description"): (4000, "chars"),
}
SHORT_FIELDS = {("app_store", "name"), ("app_store", "subtitle"), ("app_store", "keywords"),
                ("play", "title"), ("play", "short_description")}

# Other apps and companies: never in either listing.
OTHER_APPS = r"strava|garmin|runna|nike|coros|polar|suunto|zwift|fitbit|komoot|parkrun"
# The other store's platform (App Review 2.3.10; Play gets the mirror rule).
OTHER_PLATFORM = {
    "app_store": r"android|google|wear ?os|health connect|play store|galaxy",
    "play": r"iphone|ipad|ios|watchos|apple watch|apple health|healthkit|app store",
}
# Claims the product cannot back (docs/features/paywall.md: every screen is
# reachable on the free tier, and the coach has a daily cap on both tiers), in
# every shipped language. The captions' free-tier claim is held by the
# renderer's `free_tier` check; this keeps the listing text to the same story.
CLAIMS = [
    (r"unlimited|unbegrenzt|illimit[ée]|ilimitad[oa]s?|無制限|使い放題", "the coach has a daily message cap on every tier"),
    (r"\b(?:real|true)[- ]pace\b|\bvraie allure\b|\britmo real\b|\becht(?:e|es)? tempo\b",
     "grade-adjusted pace is a model estimate, never the 'real' pace"),
    (r"ad[- ]free|no ads|werbefrei|sans pub|sin anuncios|sem anúncios|広告なし", "not a claim the repo records"),
]

# What each locale's listing calls the training plan and the coach. In the
# paragraph that names Pro, the plan comes first (#1753).
PRO_LEAD = {
    "en": ("plan", "coach"), "de": ("plan", "coach"), "fr": ("plan", "coach"),
    "es": ("plan", "entrenador"), "ja": ("計画", "コーチ"),
    "pt-PT": ("plano", "treinador"), "pt-BR": ("planilha", "treinador"),
}
PRO_FIELDS = (("app_store", "description"), ("play", "full_description"))


def pro_lead_problems(locale: str, data: dict) -> list[str]:
    if locale not in PRO_LEAD:
        return []
    plan, coach = PRO_LEAD[locale]
    problems = []
    for store, field in PRO_FIELDS:
        value = data.get(store, {}).get(field)
        if not isinstance(value, list):
            continue
        where = f"{locale}: {store}.{field}"
        pro = [p for p in value if re.search(r"(?<![A-Za-z])Pro(?![a-z])", p)]
        if not pro:
            problems.append(f"{where} never says what Pro adds")
        for paragraph in pro:
            # From the word Pro on: the sentence before it may be about anything.
            text = paragraph[re.search(r"(?<![A-Za-z])Pro(?![a-z])", paragraph).start():].lower()
            at_plan, at_coach = text.find(plan.lower()), text.find(coach.lower())
            if at_plan == -1:
                problems.append(f"{where} sells Pro without naming the plan ({plan!r})")
            elif at_coach != -1 and at_coach < at_plan:
                problems.append(f"{where} sells Pro on the coach before the plan")
    return problems


WEAR_MANIFEST = HERE.parent.parent / "apps/watch_wear/android/app/src/main/AndroidManifest.xml"
# Each Wear surface a manifest can declare: the permission that binds it, and
# what each locale's Play description calls it (Wear OS's own word for it in
# that language).
WEAR_FEATURES = {
    "tile": ("BIND_TILE_PROVIDER", {
        "en": "tile", "de": "Kachel", "fr": "carte", "es": "tarjeta",
        "ja": "タイル", "pt-PT": "mosaico", "pt-BR": "bloco",
    }),
    "complication": ("BIND_COMPLICATION_PROVIDER", {
        "en": "complication", "de": "Komplikation", "fr": "complication", "es": "complicación",
        "ja": "コンプリケーション", "pt-PT": "complicação", "pt-BR": "complicação",
    }),
}


def wear_features(manifest: Path = WEAR_MANIFEST) -> list[str]:
    text = manifest.read_text() if manifest.is_file() else ""
    return [name for name, (permission, _) in WEAR_FEATURES.items() if permission in text]


def field_text(value) -> str:
    return "\n\n".join(value) if isinstance(value, list) else value


def measure(text: str, unit: str) -> int:
    return len(text.encode("utf-8")) if unit == "bytes" else len(text)


def check_locale(locale: str, data: dict, features: list[str] | None = None) -> list[str]:
    problems = []
    play_text = field_text(data.get("play", {}).get("full_description", ""))
    for feature in wear_features() if features is None else features:
        word = WEAR_FEATURES[feature][1].get(locale)
        if word and word.lower() not in play_text.lower():
            problems.append(f"{locale}: play.full_description never says {word!r}, but the Wear app "
                            f"ships a {feature} (Play rejects a Wear listing that does not name it)")
    for store in ("app_store", "play"):
        expected = {f for s, f in LIMITS if s == store}
        got = set(data.get(store, {}))
        if got != expected:
            problems.append(f"{locale}: {store} has fields {sorted(got)}, expected {sorted(expected)}")
    if set(data.get("store_locales", {})) != {"app_store", "play"}:
        problems.append(f"{locale}: store_locales must name the app_store and play locale codes")
    for (store, field), (limit, unit) in LIMITS.items():
        value = data.get(store, {}).get(field)
        if not isinstance(value, (str, list)) or not field_text(value).strip():
            problems.append(f"{locale}: {store}.{field} is empty")
            continue
        text = field_text(value)
        where = f"{locale}: {store}.{field}"
        n = measure(text, unit)
        if n > limit:
            problems.append(f"{where} is {n} {unit}, over the {limit} {unit} limit")
        if text != text.strip() or "  " in text:
            problems.append(f"{where} has stray whitespace")
        if re.search(rf"\b(?:{OTHER_APPS})\b", text, re.I):
            problems.append(f"{where} names another app or company")
        if re.search(rf"\b(?:{OTHER_PLATFORM[store]})\b", text, re.I):
            problems.append(f"{where} names another store's platform")
        for pattern, why in CLAIMS:
            if re.search(pattern, text, re.I):
                problems.append(f"{where} makes a claim it cannot ({why})")
        if (store, field) in SHORT_FIELDS:
            for p in store_rule_problems(text):
                problems.append(f"{where} {p}")
    problems += pro_lead_problems(locale, data)
    name = data.get("app_store", {}).get("name", "")
    if len(name) < 2:
        problems.append(f"{locale}: app_store.name is under 2 characters")
    keywords = data.get("app_store", {}).get("keywords", "")
    if isinstance(keywords, str) and keywords:
        words = keywords.split(",")
        for w in words:
            if w != w.strip() or not w:
                problems.append(f"{locale}: keyword {w!r} has spaces around it or is empty (each byte counts)")
            elif len(w) <= 2:
                problems.append(f"{locale}: keyword {w!r} is two characters or fewer")
            if BRAND in w.lower():
                problems.append(f"{locale}: keyword {w!r} repeats the app name, which is searchable already")
        norm = [w.strip().lower() for w in words]
        dupes = {w for w in norm if norm.count(w) > 1}
        if dupes:
            problems.append(f"{locale}: repeated keywords {sorted(dupes)}")
    return problems


def check_all(listing_dir: Path = HERE / "listing", captions_dir: Path = HERE / "captions") -> list[str]:
    problems = []
    for kind, folder in (("listing", listing_dir), ("captions", captions_dir)):
        have = {p.stem for p in folder.glob("*.json")}
        for missing in sorted(set(SHIPPED_LOCALES) - have):
            problems.append(f"{kind}: no {missing}.json for the shipped locale {missing}")
        for extra in sorted(have - set(SHIPPED_LOCALES)):
            problems.append(f"{kind}: {extra}.json is not a shipped locale ({', '.join(SHIPPED_LOCALES)})")
    for path in sorted(listing_dir.glob("*.json")):
        problems += check_locale(path.stem, json.loads(path.read_text()))
    return problems


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--show", nargs=2, metavar=("LOCALE", "STORE.FIELD"),
                    help="print one field as it is pasted (e.g. de play.full_description)")
    args = ap.parse_args(argv)
    if args.show:
        locale, dotted = args.show
        store, _, field = dotted.partition(".")
        data = json.loads((HERE / "listing" / f"{locale}.json").read_text())
        print(field_text(data[store][field]))
        return 0
    problems = check_all()
    for p in problems:
        print(f"error: {p}", file=sys.stderr)
    if problems:
        return 1
    for path in sorted((HERE / "listing").glob("*.json")):
        data = json.loads(path.read_text())
        sizes = ", ".join(f"{s}.{f} {measure(field_text(data[s][f]), u)}/{lim}"
                          for (s, f), (lim, u) in LIMITS.items())
        print(f"{path.stem}: {sizes}")
    print(f"listing text OK for {len(SHIPPED_LOCALES)} locales")
    return 0


if __name__ == "__main__":
    sys.exit(main())
