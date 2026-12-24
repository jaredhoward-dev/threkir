"""Tests for the store panel renderer (render_panels.py, store_numbers.py).

  python3 -m unittest discover -s assets/store -p 'test_*.py' -v

The fixture captures are solid-colour PNGs written at the sizes
test_fixtures/bounds.json records (its `size` key is for this test only), so
nothing binary is committed. The end-to-end render runs only where Inkscape
is installed; everything else is pure layout and data checking.
"""
from __future__ import annotations

import copy
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import render_panels as rp  # noqa: E402
from store_numbers import DataError, Numbers, resolve_caption, store_rule_problems  # noqa: E402

FIXTURES = HERE / "test_fixtures"


def write_png(path: Path, w: int, h: int, rgb=(18, 17, 23)):
    row = b"\x00" + bytes(rgb) * w
    raw = zlib.compress(row * h, 9)

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                     + chunk(b"IDAT", raw) + chunk(b"IEND", b""))


def numbers_raw() -> dict:
    return json.loads((FIXTURES / "numbers.json").read_text())


class CaptureDir:
    """A temporary capture directory: fixture bounds + numbers + PNGs."""

    def __init__(self, numbers=None, bounds=None, watch=None):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = Path(self.tmp.name)
        bounds = bounds or json.loads((FIXTURES / "bounds.json").read_text())
        for entry in bounds["captures"].values():
            write_png(self.path / entry["file"], *entry["size"])
        (self.path / "bounds.json").write_text(json.dumps(bounds))
        if watch is not False:
            # The watchOS job's own index, as the compose job merges it in.
            watch = watch or json.loads((FIXTURES / "watch.json").read_text())
            for entry in watch["captures"].values():
                write_png(self.path / entry["file"], *entry["size"], rgb=(0, 0, 0))
            (self.path / "watch.json").write_text(json.dumps(watch))
        (self.path / "numbers.json").write_text(json.dumps(numbers or numbers_raw()))

    def __enter__(self):
        return self.path

    def __exit__(self, *exc):
        self.tmp.cleanup()


class NumbersTest(unittest.TestCase):
    def test_fixture_supports_every_claim(self):
        n = Numbers(numbers_raw())
        claims = {c for p in rp.load_config()["panels"] + rp.load_config()["alternates"] for c in p.get("claims", [])}
        for claim in claims | set(rp.load_config()["claims"]):
            self.assertIsNone(n.check(claim), claim)

    def test_placeholders(self):
        v = Numbers(numbers_raw()).placeholders()
        self.assertEqual((v["slowest.km"], v["slowest.raw"], v["slowest.gap"]), ("6", "5:55", "5:08"))
        self.assertEqual((v["plan.goal_hm"], v["predictor.half_hm"], v["plan.weeks"]), ("1:45", "1:45", "12"))

    def _claim_with(self, claim, screen, **changes):
        raw = numbers_raw()
        raw["screens"][screen].update(changes)
        return Numbers(raw).check(claim)

    def _routine_claim_with(self, index, **changes):
        raw = numbers_raw()
        raw["screens"]["routine"]["exercises"][index].update(changes)
        return Numbers(raw).check("routine_sets_planned")

    def test_screen_claims_refuse_a_missing_screen(self):
        raw = numbers_raw()
        del raw["screens"]
        n = Numbers(raw)
        self.assertIn("no screens.session", n.check("session_plan_yoga_steps"))
        self.assertIn("no screens.routine", n.check("routine_sets_planned"))
        self.assertIn("no screens.live_run", n.check("live_run_map_trace"))
        self.assertIn("no screens.club", n.check("club_event_and_posts"))
        self.assertIn("no screens.park_board", n.check("park_board_ranked"))

    def test_live_run_claim_thresholds(self):
        claim = "live_run_map_trace"
        self.assertIsNone(self._claim_with(claim, "live_run", elapsed_s=180, distance_m=400, trace_points=100,
                                           map_share=0.5))
        self.assertIn("paused", self._claim_with(claim, "live_run", paused=True))
        self.assertIn("at least 3:00", self._claim_with(claim, "live_run", elapsed_s=179))
        self.assertIn("at least 400 m", self._claim_with(claim, "live_run", distance_m=399))
        self.assertIn("at least 100", self._claim_with(claim, "live_run", trace_points=99))
        self.assertIn("at least half", self._claim_with(claim, "live_run", map_share=0.49))

    def test_club_claim_thresholds(self):
        claim = "club_event_and_posts"
        self.assertIsNone(self._claim_with(claim, "club", posts_in_view=2))
        self.assertIn("next event", self._claim_with(claim, "club", event_in_view=False))
        self.assertIn("going count", self._claim_with(claim, "club", going=None))
        self.assertIn("going count", self._claim_with(claim, "club", going_in_view=False))
        self.assertIn("at least 2", self._claim_with(claim, "club", posts_in_view=1))

    def test_park_board_claim_thresholds(self):
        claim = "park_board_ranked"
        self.assertIn("fastest first", self._claim_with(claim, "park_board", times_s=[2458, 2391, 2547, 2689, 2902]))
        self.assertIn("at least 5", self._claim_with(claim, "park_board", rows_in_view=4))
        self.assertIn("at least 5", self._claim_with(claim, "park_board", rows_in_view=6))

    def test_session_claim_thresholds(self):
        claim = "session_plan_yoga_steps"
        self.assertIsNone(self._claim_with(claim, "session", movements=6, movements_in_view=4))
        self.assertIn("at least 6", self._claim_with(claim, "session", movements=5, movements_in_view=4))
        self.assertIn("4 in view", self._claim_with(claim, "session", movements=7, movements_in_view=3))
        self.assertIn("not the plan's rows", self._claim_with(claim, "session", movements=6, movements_in_view=7))
        self.assertIn("says yoga", self._claim_with(claim, "session", discipline="Pilates"))
        self.assertIn("each side", self._claim_with(claim, "session", each_side_in_view=False))

    def test_routine_claim_thresholds(self):
        claim = "routine_sets_planned"
        raw = numbers_raw()
        raw["screens"]["routine"]["exercises"] = raw["screens"]["routine"]["exercises"][:3]
        raw["screens"]["routine"]["exercise_count"] = 3
        self.assertIn("at least 4", Numbers(raw).check(claim))
        self.assertIn("count of 5", self._claim_with(claim, "routine", exercise_count=5))
        self.assertIn("draws 2 set rows against 3",
                      self._routine_claim_with(3, sets_drawn=2))
        self.assertIn("fewer than 2 sets", self._routine_claim_with(3, sets=1, sets_drawn=1))
        self.assertIn("Plank's card is not wholly in view", self._routine_claim_with(3, in_view=False))

    def test_slowest_index_must_match_splits(self):
        raw = numbers_raw()
        raw["run"]["slowest_km"] = 5
        with self.assertRaisesRegex(DataError, "km 6 has the slowest"):
            Numbers(raw)

    def test_slowest_must_be_uphill(self):
        raw = numbers_raw()
        raw["run"]["splits"][5]["elev_delta_m"] = -2
        self.assertIn("net climb", Numbers(raw).check("slowest_km_uphill"))

    def test_gap_under_30_fails(self):
        raw = numbers_raw()
        raw["run"]["splits"][5]["raw"] = "5:37"  # 29 s over 5:08, still the slowest
        self.assertIn("30 s/km", Numbers(raw).check("slowest_gap_at_least_30"))

    def test_predicted_half_must_read_as_goal(self):
        raw = numbers_raw()
        raw["predictor"]["rungs"]["half"]["time"] = "1:45:30"  # rounds to 1:46
        self.assertIn("1:45:00 to 1:45:29", Numbers(raw).check("predicted_half_is_goal"))
        raw["predictor"]["rungs"]["half"]["time"] = "1:44:59"  # truncates to 1:44
        self.assertIsNotNone(Numbers(raw).check("predicted_half_is_goal"))

    def test_vdot_must_follow_goal(self):
        raw = numbers_raw()
        raw["plan"]["vdot"] = "45.0"
        self.assertIn("42.6", Numbers(raw).check("vdot_matches_goal"))

    def test_pacing_and_tier(self):
        raw = numbers_raw()
        raw["run"]["pacing"]["grade_adjusted"]["verdict"] = "positive"
        raw["tier"] = "pro"
        n = Numbers(raw)
        self.assertIsNotNone(n.check("raw_positive_gap_even"))
        self.assertIsNotNone(n.check("free_tier"))

    def test_alt_needs_gap_near_median(self):
        raw = numbers_raw()
        raw["run"]["splits"][5]["gap"] = "5:00"
        self.assertIsNotNone(Numbers(raw).check("slowest_gap_near_median"))


class CaptionTest(unittest.TestCase):
    values = Numbers(numbers_raw()).placeholders()

    def test_resolves_with_accent(self):
        out = resolve_caption("x", {"kicker": "Your slowest km", "headline": ["{slowest.raw} up the hill."],
                                    "accent": ["{slowest.raw}"]}, ["slowest"], self.values)
        self.assertEqual(out["headline"], ["5:55 up the hill."])
        self.assertEqual(out["accent"], ["5:55"])

    def test_typed_number_fails(self):
        with self.assertRaisesRegex(DataError, "types a number"):
            resolve_caption("x", {"headline": ["5:52 up the hill."]}, ["slowest"], self.values)

    def test_number_from_another_screen_fails(self):
        with self.assertRaisesRegex(DataError, "not on this panel's screen"):
            resolve_caption("x", {"headline": ["a {plan.goal_hm} half."]}, ["predictor"], self.values)

    def test_subline_is_optional(self):
        out = resolve_caption("x", {"headline": ["Splits and zones."]}, [], self.values)
        self.assertNotIn("subline", out)

    def test_store_rules(self):
        for bad in ("Free splits", "Best app", "Try it now", "Strava sync", "10 miles", "Unlock zones",
                    "The REAL pace"):
            self.assertTrue(store_rule_problems(bad), bad)
        for good in ("Splits and zones.", "Nothing locked.", "Your slowest km", "wasn’t slow.",
                     "A coach that reads your plan"):
            self.assertEqual(store_rule_problems(good), [], good)

    def test_translated_store_rules(self):
        for bad in ("Kostenlos laufen", "Le meilleur plan", "Mi km más lento", "Ritmo real", "無料で走る",
                    "Jetzt laden"):
            self.assertTrue(store_rule_problems(bad), bad)
        for good in ("Nichts gesperrt.", "Rien de verrouillé.", "Tu km más lento", "ロックなし。"):
            self.assertEqual(store_rule_problems(good), [], good)

    def test_every_shipped_caption_resolves(self):
        config = rp.load_config()
        deferred = config.get("deferred_locales", {})
        for locale_file in (HERE / "captions").glob("*.json"):
            captions = json.loads(locale_file.read_text())
            for target, _, panels in rp.panel_sets(config, list(config["targets"])):
                _, _, problems = rp.prepare(config, captions, Numbers(numbers_raw()), target, panels,
                                            locale_file.stem)
                if locale_file.stem in deferred:
                    # Linted like any locale; only the font may stop it. When
                    # the font can draw it, drop it from deferred_locales.
                    self.assertTrue(problems, f"{locale_file.stem} renders now; drop it from deferred_locales")
                    self.assertTrue(all("no glyph" in p for p in problems), problems)
                else:
                    self.assertEqual(problems, [], locale_file.name)

    def test_every_rendered_locale_fits_every_target(self):
        config = rp.load_config()
        locales = [p.stem for p in (HERE / "captions").glob("*.json")
                   if p.stem not in config.get("deferred_locales", {})]
        self.assertIn("de", locales)
        self.assertIn("ja", locales)
        with CaptureDir() as d:
            captures, n = rp.load_capture_dir(d)
            for locale in locales:
                captions = json.loads((HERE / "captions" / f"{locale}.json").read_text())
                for tgt, name, panels in rp.panel_sets(config, list(config["targets"])):
                    resolved, values, problems = rp.prepare(config, captions, n, tgt, panels, locale)
                    self.assertEqual(problems, [], locale)
                    for panel in panels:
                        with self.subTest(locale=locale, target=name, panel=panel["id"]):
                            rp.compose(panel, tgt, config["targets"][tgt], resolved[panel["id"]], captures, n, values)

    def test_a_character_the_font_cannot_draw_fails(self):
        config = rp.load_config()
        panel = {"id": "x", "numbers": [], "claims": []}
        local = {"claims": [], "locale_fonts": config["locale_fonts"]}

        def problems(line, locale):
            return rp.prepare(local, {"x": {"headline": [line]}}, Numbers(numbers_raw()), "play-phone",
                              [panel], locale)[2]
        # Hangul is in no face the panels carry.
        self.assertTrue(any("no glyph" in p for p in problems("달리기", "ja")))
        # Japanese draws only where the locale names the fallback face.
        self.assertEqual(problems("遅くなかった。", "ja"), [])
        self.assertTrue(any("Manrope has no glyph" in p for p in problems("遅くなかった。", "de")))
        self.assertTrue(any("no glyph" in p for p in problems("遅くなかった。", None)))
        # A kanji outside the subset fails with the face named, so the fix
        # (rerun gen-noto-jp-panels.py) is findable.
        self.assertTrue(any("Manrope or Noto Sans JP Panels has no glyph for '鬱'" in p
                            for p in problems("鬱", "ja")))
        self.assertNotIn("ja", config.get("deferred_locales", {}))
        self.assertIn("ja", rp.default_locales(config))


class LocaleFontTest(unittest.TestCase):
    def test_every_locale_font_has_metrics_at_every_caption_weight(self):
        import font_metrics
        for locale, family in rp.load_config()["locale_fonts"].items():
            self.assertTrue((HERE / "captions" / f"{locale}.json").is_file(), locale)
            directory, stem, weights = font_metrics.FALLBACKS[family]
            self.assertEqual(set(weights), {500, 700, 800}, family)
            for name in weights.values():
                self.assertTrue((directory / f"{stem}-{name}.otf").is_file(), name)
            self.assertTrue((directory / "OFL.txt").is_file())

    def test_japanese_is_measured_in_the_fallback_not_as_notdef(self):
        import font_metrics
        fb = "Noto Sans JP Panels"
        # Kana and kanji are full-width (1 em) in Noto Sans CJK; Latin and
        # digits in a mixed line keep Manrope's advances.
        self.assertAlmostEqual(font_metrics.text_width("走る。", 100, 800, fallback=fb), 300, delta=1)
        self.assertEqual(font_metrics.text_width("1:52", 100, 800, fallback=fb),
                         font_metrics.text_width("1:52", 100, 800))
        self.assertEqual(font_metrics.missing_glyphs("走る。1:52", 800, fb), [])
        self.assertEqual(font_metrics.missing_glyphs("走", 800), ["走"])

    def test_ja_headline_names_the_fallback_family(self):
        config = rp.load_config()
        captions = json.loads((HERE / "captions" / "ja.json").read_text())
        opener = next(p for p in config["panels"] if p["id"] == "opener")
        with CaptureDir() as d:
            _, n = rp.load_capture_dir(d)
            resolved, _, problems = rp.prepare(config, captions, n, "play-phone", [opener], "ja")
        self.assertEqual(problems, [])
        svg, report = rp.compose(opener, "play-phone", config["targets"]["play-phone"], resolved["opener"],
                                 {}, n, {})
        self.assertIn("font-family=\"Manrope, 'Noto Sans JP Panels'\"", svg)
        self.assertGreaterEqual(report["headline_px"] / 1080, rp.HEAD_MIN_W)


class LayoutTest(unittest.TestCase):
    def compose_all(self, numbers=None, bounds=None, target="play-phone"):
        config = rp.load_config()
        captions = json.loads((HERE / "captions" / "en.json").read_text())
        with CaptureDir(numbers, bounds) as d:
            captures, n = rp.load_capture_dir(d)
            out = {}
            for tgt, name, panels in rp.panel_sets(config, [target]):
                resolved, values, problems = rp.prepare(config, captions, n, tgt, panels)
                self.assertEqual(problems, [])
                for panel in panels:
                    out[(name, panel["id"])] = rp.compose(panel, tgt, config["targets"][tgt],
                                                          resolved[panel["id"]], captures, n, values)
            return out

    def test_every_panel_composes_at_both_sizes(self):
        for target, count in (("play-phone", 8), ("appstore-6.9", 10)):
            out = self.compose_all(target=target)
            self.assertEqual(len([k for k in out if k[0] == target]), count)
        play = self.compose_all()
        self.assertIn(("play-phone-variant-b", "slowest-km-alt"), play)
        self.assertIn(("play-phone", "wrist"), play)
        self.assertNotIn(("play-phone", "watch"), play)
        self.assertNotIn(("play-phone-watch", "watch"), play)
        self.assertNotIn(("play-phone", "splits-zones"), play)
        self.assertNotIn(("play-phone", "pacing"), play)
        self.assertNotIn(("play-phone", "gym-routine"), play)
        apps = self.compose_all(target="appstore-6.9")
        self.assertNotIn(("appstore-6.9", "pacing"), apps)
        self.assertNotIn(("appstore-6.9", "splits-zones"), apps)
        self.assertNotIn(("appstore-6.9", "wrist"), apps)
        self.assertIn(("appstore-6.9-watch", "watch"), apps)
        self.assertIn(("appstore-6.9", "gym-routine"), apps)
        for panel in ("live-run", "club", "park-course"):
            self.assertIn(("play-phone", panel), play)
            self.assertIn(("appstore-6.9", panel), apps)

    def test_a_target_refuses_more_panels_than_its_store_takes(self):
        config = rp.load_config()
        config["targets"]["play-phone"]["max_panels"] = 3
        with self.assertRaisesRegex(rp.RenderError, "at most 3 screenshots"):
            list(rp.panel_sets(config, ["play-phone"]))

    def test_play_lists_the_watches_and_the_app_store_keeps_them_to_a_variant(self):
        config = rp.load_config()
        sets = {name: [p["id"] for p in panels]
                for _, name, panels in rp.panel_sets(config, list(config["targets"]))}
        self.assertEqual(sets["play-phone"], ["opener", "plan", "slowest-km", "coach", "wrist", "live-run",
                                              "club", "park-course"])
        self.assertEqual(sets["appstore-6.9"], ["opener", "plan", "slowest-km", "coach", "predictor", "live-run",
                                                "club", "park-course", "session-plan", "gym-routine"])
        self.assertNotIn("play-phone-watch", sets)
        for target in ("appstore-6.9", "appstore-6.3"):
            self.assertNotIn("wrist", sets[target])
            self.assertNotIn("watch", sets[target])
            self.assertIn("watch", sets[f"{target}-watch"], target)

    def test_a_variant_refuses_to_replace_a_panel_its_target_lacks(self):
        config = rp.load_config()
        config["variants"] = [{"name": "x", "targets": ["appstore-6.9"],
                               "replace": {"splits-zones": "watch"}}]
        with self.assertRaisesRegex(rp.RenderError, "variant x replaces splits-zones"):
            list(rp.panel_sets(config, ["appstore-6.9"]))

    def test_layout_follows_the_spec(self):
        out = self.compose_all()
        svg, report = out[("play-phone", "slowest-km")]
        self.assertEqual(report["headline_px"], 112)
        self.assertEqual(report["card"][:3], [60, 470, 960])
        self.assertGreaterEqual(min(report["contrast"].values()), 4.5)
        self.assertIn('fill="#EC8B7A">5:55</tspan>', svg)
        # The callout replaces the captured row and the other rows are dimmed:
        # the fixture's 8 rows exceed the 7-row window, which keeps km 3-8
        # around the slowest (km 6), so 5 rows are dimmed.
        self.assertIn(">Grade-adj.</text>", svg)
        self.assertEqual(svg.count('fill-opacity="0.55"'), 5)
        _, coach = out[("play-phone", "coach")]
        # Three lines move the card's top bound one step; the coach centres
        # its card in the room below, so it sits at or under that bound.
        self.assertGreaterEqual(coach["card"][1], 590)

    def test_appstore_scale(self):
        _, report = self.compose_all(target="appstore-6.9")[("appstore-6.9", "slowest-km")]
        self.assertEqual(report["headline_px"], 137)
        self.assertEqual(report["card"][:2], [73, 574])

    def test_split_window_drops_rows_far_from_the_slowest(self):
        bounds = json.loads((FIXTURES / "bounds.json").read_text())
        sections = bounds["captures"]["run-splits"]["sections"]
        step = sections["split-row-2"][1] - sections["split-row-1"][1]
        hint = sections.pop("splits-hint")
        for km in range(9, 13):  # twelve rows: more than the window's nine
            sections[f"split-row-{km}"] = [0, sections["split-row-8"][1] + (km - 8) * step, 960, step]
        hint[1] = sections["split-row-12"][1] + step
        sections["splits-hint"] = hint
        bounds["captures"]["run-splits"]["size"][1] = hint[1] + hint[3] + 200
        config = rp.load_config()
        with CaptureDir(bounds=bounds) as d:
            captures, n = rp.load_capture_dir(d)
            panel = next(p for p in config["panels"] if p["id"] == "slowest-km")
            pieces = rp.build_stack(panel, "play-phone", captures, n.placeholders(), 960, 1)
        images = [p for p in pieces if isinstance(p, rp.ImagePiece)]
        kept = sum(p.y1 - p.y0 for p in images)
        # header + rows 2-5 and 7-8 (the window around km 6) + hint, no rows 1 or 9-12
        self.assertLess(kept, (hint[1] + hint[3]) - sections["gap-header"][1] - 5 * step)

    def test_explicit_rect_fallback(self):
        bounds = json.loads((FIXTURES / "bounds.json").read_text())
        bounds["captures"]["plan"]["sections"] = {}
        config = copy.deepcopy(rp.load_config())
        plan = next(p for p in config["panels"] if p["id"] == "plan")
        with CaptureDir(bounds=bounds) as d:
            captures, n = rp.load_capture_dir(d)
            with self.assertRaisesRegex(rp.RenderError, "no fallback rect"):
                rp.build_stack(plan, "play-phone", captures, n.placeholders(), 960, 1)
            plan["crops"][0]["rect"] = [0, 290, 1080, 1282]
            pieces = rp.build_stack(plan, "play-phone", captures, n.placeholders(), 960, 1)
        self.assertEqual(len(pieces), 1)
        self.assertAlmostEqual(pieces[0].height, 1282 * 960 / 1080)

    def test_wrong_theme_or_width_fails(self):
        bounds = json.loads((FIXTURES / "bounds.json").read_text())
        bounds["captures"]["run-splits"]["theme"] = "light"
        with self.assertRaisesRegex(rp.RenderError, "is light, the panel needs dark"):
            self.compose_all(bounds=bounds)
        bounds = json.loads((FIXTURES / "bounds.json").read_text())
        bounds["captures"]["run-splits"]["dpr"] = 2.625
        with self.assertRaisesRegex(rp.RenderError, "366 dp wide"):
            self.compose_all(bounds=bounds)

    def test_forbidden_widget_inside_a_crop_fails(self):
        bounds = json.loads((FIXTURES / "bounds.json").read_text())
        coach = bounds["captures"]["coach"]
        ctx, last = coach["sections"]["coach-context"], coach["sections"]["coach-last-exchange"]
        # Below the chips and above the thread, as the app draws it: no crop
        # reaches it, so the panel renders.
        coach["forbidden"] = {"coach-limit-banner": [0, ctx[1] + ctx[3], 1080, 40]}
        self.compose_all(bounds=bounds)
        # Inside the last exchange: refused.
        coach["forbidden"] = {"coach-limit-banner": [0, last[1] + 100, 1080, 40]}
        with self.assertRaisesRegex(rp.RenderError, "shows coach-limit-banner"):
            self.compose_all(bounds=bounds)

    def test_pad_stops_at_a_forbidden_widget(self):
        bounds = json.loads((FIXTURES / "bounds.json").read_text())
        card = bounds["captures"]["progress"]["sections"]["predictor-card"]
        bounds["captures"]["progress"]["forbidden"] = {"banner": [0, card[1] + card[3] + 6, 960, 30]}
        config = rp.load_config()
        panel = next(p for p in config["panels"] if p["id"] == "predictor")
        with CaptureDir(bounds=bounds) as d:
            captures, _ = rp.load_capture_dir(d)
            r = rp._crop_rect(panel["crops"][0], captures["progress"], "play-phone", 3.0)
        self.assertEqual(r[3], card[1] + card[3] + 6)

    def test_too_long_headline_fails(self):
        caption = {"headline": ["A coach that reads your plan and runs."], "accent": []}
        with self.assertRaisesRegex(rp.RenderError, "rewrite the line"):
            rp.headline_svg(1080, 1920, "dark", caption, {"id": "coach"})

    def test_ground_sampler_matches_the_spec(self):
        self.assertEqual(rp.ground_colour("light", 1080, 1920, 0, 0), (1.0, 1.0, 1.0))
        r, g, b = rp.ground_colour("dark", 1080, 1920, 0, 1920)
        self.assertAlmostEqual(r * 255, 0x12, delta=1)


def device_panel(**screen) -> dict:
    return {"id": "plan-device", "kind": "device", "ground": "light", "theme": "light", "numbers": [],
            "screen": {"capture": "plan", **screen}}


class DeviceTest(unittest.TestCase):
    caption = {"headline": ["Twelve weeks", "to race day."], "accent": []}

    def compose(self, panel, bounds=None, target="play-phone"):
        config = rp.load_config()
        with CaptureDir(bounds=bounds) as d:
            captures, n = rp.load_capture_dir(d)
            return rp.compose(panel, target, config["targets"][target], self.caption, captures, n, {})

    def test_frame_source_and_export_agree(self):
        frame = rp.load_frame()
        self.assertEqual((frame["width"], frame["height"]), (1000, 2134))
        sx, sy, sw, sh = frame["screen"]
        self.assertAlmostEqual(sw / sh, 9 / 20, places=3)  # the Pixel 6 captures' 1080x2400
        self.assertLessEqual(sx + sw, frame["width"])
        self.assertLessEqual(sy + sh, frame["height"])
        w, h, depth, colour = rp.png_header(rp.FRAME_PNG)
        self.assertEqual((w, h, depth, colour), (2000, 4268, 8, 6))  # 2x, RGBA

    def test_composites_the_capture_into_the_frame(self):
        svg, report = self.compose(device_panel())
        x, y, w, h = report["device"]
        self.assertEqual(y, 470)                       # where a card would start
        self.assertEqual(y + h, 1920 - 80)             # as tall as the room allows
        self.assertAlmostEqual(w / h, 1000 / 2134, places=2)
        self.assertAlmostEqual(x, (1080 - w) / 2, delta=1)
        self.assertEqual(report["screen_from_px"], 0)
        self.assertIn('clip-path="url(#screen)"', svg)
        self.assertIn("plan.png", svg)
        # The frame is drawn over the capture, so its bezel hides the clip edge.
        self.assertLess(svg.index("plan.png"), svg.index("device-frame.png"))
        self.assertGreaterEqual(min(report["contrast"].values()), 4.5)

    def test_width_is_capped_on_a_short_panel(self):
        _, report = self.compose(device_panel(), target="appstore-6.9")
        self.assertLessEqual(report["device"][2], rp.DEVICE_MAX_W * 1320 + 1)

    def test_scrolls_to_a_section_and_clamps_at_the_end(self):
        bounds = json.loads((FIXTURES / "bounds.json").read_text())
        week = bounds["captures"]["plan"]["sections"]["plan-week"]
        _, report = self.compose(device_panel(**{"from": "plan-week"}), bounds)
        # The fixture capture is shorter than a screen past plan-week, so the
        # window stops at the capture's bottom instead of showing empty screen.
        self.assertLessEqual(report["screen_from_px"], week[1])
        bounds["captures"]["plan"]["size"][1] = 6000
        _, report = self.compose(device_panel(**{"from": "plan-week", "pad_top_dp": 8}), bounds)
        self.assertEqual(report["screen_from_px"], round(week[1] - 8 * 2.625))

    def test_refuses_a_missing_section_a_wrong_theme_or_a_forbidden_widget(self):
        with self.assertRaisesRegex(rp.RenderError, "no section 'nope'"):
            self.compose(device_panel(**{"from": "nope"}))
        panel = device_panel()
        panel["theme"] = panel["ground"] = "dark"
        with self.assertRaisesRegex(rp.RenderError, "is light, the panel needs dark"):
            self.compose(panel)
        bounds = json.loads((FIXTURES / "bounds.json").read_text())
        bounds["captures"]["plan"]["forbidden"] = {"usage-banner": [0, 300, 1080, 40]}
        with self.assertRaisesRegex(rp.RenderError, "shows usage-banner"):
            self.compose(device_panel(), bounds)

    def test_unknown_kind_fails(self):
        panel = device_panel()
        panel["kind"] = "tablet"
        with self.assertRaisesRegex(rp.RenderError, "unknown panel kind 'tablet'"):
            self.compose(panel)

    @unittest.skipUnless(shutil.which("magick"), "needs ImageMagick 7")
    def test_export_is_current_with_its_source(self):
        with tempfile.TemporaryDirectory() as tmp:
            fresh = Path(tmp) / "frame.png"
            subprocess.run(["bash", str(HERE / "gen-device-frame.sh"), str(fresh)], check=True,
                           capture_output=True)
            diff = subprocess.run(["magick", "compare", "-metric", "AE", "-fuzz", "2%", str(fresh),
                                   str(rp.FRAME_PNG), "null:"], capture_output=True, text=True)
            self.assertEqual(diff.stderr.split()[0], "0", "device-frame.png is stale: run gen-device-frame.sh")


def watch_panel() -> dict:
    """The App Store's watch panel, with a Wear render in the round frame
    added for Play so both frames are composed."""
    panel = copy.deepcopy(next(p for p in rp.load_config()["alternates"] if p["id"] == "watch"))
    panel["watch"]["play-phone"] = {"frame": "round", "file": "wear/en-US/01-running.png"}
    return panel


class WatchTest(unittest.TestCase):
    caption = {"headline": ["Record on", "your wrist, read it", "on your phone."], "accent": []}

    def compose(self, panel=None, target="play-phone", watch=None):
        config = rp.load_config()
        with CaptureDir(watch=watch) as d:
            captures, n = rp.load_capture_dir(d)
            return rp.compose(panel or watch_panel(), target, config["targets"][target], self.caption,
                              captures, n, {})

    def test_frames_source_and_export_agree(self):
        round_, rect_ = rp.load_watch_frame("round"), rp.load_watch_frame("rect")
        # The round screen is the Wear renders' 454 px; the rect one the
        # 46 mm simulator's 416:496. Both screens are centred in the frame,
        # which gen-watch-frames.sh checks by the export's alpha.
        self.assertEqual(round_["screen"][2:], (454.0, 454.0))
        self.assertAlmostEqual(rect_["screen"][2] / rect_["screen"][3], 416 / 496, places=3)
        for frame in (round_, rect_):
            x, y, w, h = frame["screen"]
            self.assertAlmostEqual(x + w / 2, frame["width"] / 2)
            self.assertAlmostEqual(y + h / 2, frame["height"] / 2)
            cx, cy, cw, ch = frame["case"]
            self.assertTrue(cx < x and cy < y and cx + cw > x + w and cy + ch > y + h, "the case holds the screen")
            pw, ph, depth, colour = rp.png_header(frame["png"])
            self.assertEqual((pw, ph, depth, colour), (2 * frame["width"], 2 * frame["height"], 8, 6))

    def test_composes_a_wear_render_in_the_round_frame(self):
        svg, report = self.compose()
        self.assertEqual(report["watch_frame"], "round")
        px, py, pw, ph = report["device"]
        wx, wy, ww, wh = report["watch"]
        self.assertEqual(px, rp.MARGIN)                         # phone on the headline margin
        # Where a card would start under a three-line headline.
        self.assertAlmostEqual(py, rp.CARD_Y + round(1080 * rp.HEAD_W) * rp.LEAD, delta=1)
        self.assertAlmostEqual(py + ph, 1920 - 80, delta=1)     # as tall as the room allows
        self.assertEqual(ww, round(rp.WATCH_W * 1080))
        self.assertEqual(wx + ww, 1080 - rp.MARGIN)             # watch on the right margin
        self.assertEqual(wy + wh, round(py + ph - rp.WATCH_DROP * ph))
        self.assertLess(wx, px + pw)                            # overlapping the phone
        self.assertIn("wear/en-US/01-running.png", svg)
        self.assertIn("watch-frame-round.png", svg)
        self.assertIn("<circle", svg)
        # Drawn phone, then watch over it, then the frame over its screen.
        self.assertLess(svg.index("device-frame.png"), svg.index("01-running.png"))
        self.assertLess(svg.index("01-running.png"), svg.index("watch-frame-round.png"))
        self.assertGreaterEqual(min(report["contrast"].values()), 4.5)

    def test_app_store_composes_the_watchos_capture_in_the_rect_frame(self):
        svg, report = self.compose(target="appstore-6.9")
        self.assertEqual(report["watch_frame"], "rect")
        self.assertIn("watch-running.png", svg)
        self.assertIn("watch-frame-rect.png", svg)
        self.assertNotIn("01-running.png", svg)
        self.assertLessEqual(report["device"][2], rp.WATCH_PHONE_MAX_W * 1320 + 1)

    def test_is_deterministic(self):
        (a, ra), (b, rb) = self.compose(), self.compose()
        self.assertEqual(ra, rb)
        # Only the temporary capture directory's name differs between runs.
        strip = lambda svg: re.sub(r"file://[^\"]*/(tmp[^/\"]+)/", "file://CAPTURES/", svg)
        self.assertEqual(strip(a), strip(b))

    def test_fails_on_a_missing_input(self):
        with self.assertRaisesRegex(rp.RenderError, "no capture 'watch-running'.*capture-watchos.sh"):
            self.compose(target="appstore-6.9", watch=False)
        panel = watch_panel()
        panel["watch"]["play-phone"]["file"] = "wear/en-US/99-missing.png"
        with self.assertRaisesRegex(rp.RenderError, "99-missing.png is missing"):
            self.compose(panel)
        panel = watch_panel()
        del panel["watch"]["play-phone"]
        with self.assertRaisesRegex(rp.RenderError, "no watch screen for play-phone"):
            self.compose(panel)
        panel = watch_panel()
        panel["watch"]["play-phone"]["frame"] = "oval"
        with self.assertRaisesRegex(rp.RenderError, "unknown watch frame 'oval'"):
            self.compose(panel)
        panel = watch_panel()
        panel["screen"] = {"capture": "nope"}
        with self.assertRaisesRegex(rp.RenderError, "no capture 'nope'"):
            self.compose(panel)

    def test_round_frame_refuses_a_non_square_screen(self):
        panel = watch_panel()
        panel["watch"]["appstore-6.9"]["frame"] = "round"
        with self.assertRaisesRegex(rp.RenderError, "416x496; a round watch screen needs a square"):
            self.compose(panel, target="appstore-6.9")

    def test_watch_index_may_not_shadow_a_phone_capture(self):
        watch = json.loads((FIXTURES / "watch.json").read_text())
        watch["captures"]["plan"] = {**watch["captures"].pop("watch-running"), "file": "plan-watch.png"}
        with self.assertRaisesRegex(rp.RenderError, r"both name \['plan'\]"):
            self.compose(target="appstore-6.9", watch=watch)

    def test_wear_renders_are_play_sized_squares(self):
        for png in sorted((HERE / "wear" / "en-US").glob("*.png")):
            w, h, _, _ = rp.png_header(png)
            self.assertEqual((w, h), (454, 454), png.name)

    @unittest.skipUnless(shutil.which("magick"), "needs ImageMagick 7")
    def test_exports_are_current_with_their_sources(self):
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run(["bash", str(HERE / "watch" / "gen-watch-frames.sh"), tmp], check=True,
                           capture_output=True)
            for shape in rp.WATCH_SHAPES:
                diff = subprocess.run(["magick", "compare", "-metric", "AE", "-fuzz", "2%",
                                       str(Path(tmp) / f"watch-frame-{shape}.png"),
                                       str(rp.WATCH_DIR / f"watch-frame-{shape}.png"), "null:"],
                                      capture_output=True, text=True)
                self.assertEqual(diff.stderr.split()[0], "0",
                                 f"watch-frame-{shape}.png is stale: run watch/gen-watch-frames.sh")


def watches_panel() -> dict:
    return copy.deepcopy(next(p for p in rp.load_config()["panels"] if p["id"] == "wrist"))


class WatchesTest(unittest.TestCase):
    caption = {"headline": ["Record from", "your wrist. Tile", "and watch face."], "accent": []}

    def compose(self, panel=None, caption=None):
        config = rp.load_config()
        with CaptureDir() as d:
            captures, n = rp.load_capture_dir(d)
            return rp.compose(panel or watches_panel(), "play-phone", config["targets"]["play-phone"],
                              caption or self.caption, captures, n, {})

    def test_is_fourth_in_plays_listing_only(self):
        config = rp.load_config()
        panel = watches_panel()
        self.assertEqual(panel["targets"], ["play-phone"])
        self.assertEqual(list(panel["watches"]), ["play-phone"])
        self.assertEqual([spec["file"] for spec in panel["watches"]["play-phone"]],
                         ["wear/en-US/01-running.png", "wear/en-US/03-tile.png",
                          "wear/en-US/04-complication.png"])
        _, _, listing = next(rp.panel_sets(config, ["play-phone"]))
        self.assertEqual(listing[4]["id"], "wrist")
        self.assertEqual(len(listing), config["targets"]["play-phone"]["max_panels"])

    def test_three_round_watches_fill_the_room_under_the_headline(self):
        svg, report = self.compose()
        hero, upper, lower = report["watches"]
        top = rp.CARD_Y + round(1080 * rp.HEAD_W) * rp.LEAD     # under a three-line headline
        floor = 1920 - rp.CARD_BOTTOM
        self.assertEqual(hero[2], round(rp.WATCHES_HERO_W * 1080))
        self.assertEqual(upper[2:], lower[2:])
        self.assertEqual(upper[2], round(rp.WATCHES_SIDE_W * 1080))
        self.assertEqual(hero[0], rp.MARGIN)                    # large watch on the headline margin
        for x, y, w, h in (upper, lower):
            self.assertEqual(x + w, 1080 - rp.MARGIN)           # smaller ones on the right margin
        for x, y, w, h in report["watches"]:
            self.assertGreaterEqual(y, top - 1)                 # nothing under the headline
            self.assertLessEqual(y + h, floor + 1)              # nothing off the panel
        # Centred in the room, the large watch level with the gap between the others.
        self.assertAlmostEqual(upper[1] - top, floor - (lower[1] + lower[3]), delta=2)
        self.assertAlmostEqual(hero[1] + hero[3] / 2, (upper[1] + lower[1] + lower[3]) / 2, delta=1)
        self.assertLessEqual(upper[1] + upper[3], lower[1])     # the smaller two never touch
        # The large case sits over the edge of each smaller case and clear of its screen.
        frame = rp.load_watch_frame("round")
        case, screen = frame["case_rx"] / frame["width"], frame["screen_rx"] / frame["width"]
        for x, y, w, h in (upper, lower):
            apart = ((x + w / 2 - hero[0] - hero[2] / 2) ** 2 + (y + h / 2 - hero[1] - hero[3] / 2) ** 2) ** 0.5
            self.assertAlmostEqual(apart, (hero[2] + w) * case - rp.WATCHES_TUCK, delta=2)
            self.assertGreater(apart, hero[2] * case + w * screen)
        self.assertNotIn("device-frame.png", svg)               # no phone
        self.assertEqual(svg.count("watch-frame-round.png"), 3)
        self.assertEqual(svg.count("<clipPath id=\"watch-screen-"), 3)
        # The smaller watches first, the large one over them, each frame over its screen.
        order = [svg.index(name) for name in ("03-tile.png", "04-complication.png", "01-running.png")]
        self.assertEqual(order, sorted(order))
        frames = [m.start() for m in re.finditer("watch-frame-round.png", svg)]
        self.assertTrue(order[0] < frames[0] < order[1] < frames[1] < order[2] < frames[2])
        self.assertLess(frames[2], svg.index("Record from"))
        self.assertGreaterEqual(min(report["contrast"].values()), 4.5)

    def test_is_deterministic(self):
        self.assertEqual(self.compose(), self.compose())

    def test_fails_on_a_missing_or_wrong_input(self):
        panel = watches_panel()
        panel["watches"]["play-phone"][1]["file"] = "wear/en-US/99-missing.png"
        with self.assertRaisesRegex(rp.RenderError, "99-missing.png is missing"):
            self.compose(panel)
        panel = watches_panel()
        panel["watches"]["play-phone"][2]["frame"] = "oval"
        with self.assertRaisesRegex(rp.RenderError, "unknown watch frame 'oval'"):
            self.compose(panel)
        panel = watches_panel()
        panel["watches"]["play-phone"][0]["frame"] = "rect"
        with self.assertRaisesRegex(rp.RenderError, "01-running.png is in a rect frame"):
            self.compose(panel)
        panel = watches_panel()
        panel["watches"]["play-phone"][2] = {"frame": "round", "capture": "watch-running"}
        with self.assertRaisesRegex(rp.RenderError, "416x496; a round watch screen needs a square"):
            self.compose(panel)
        panel = watches_panel()
        panel["watches"]["play-phone"][0] = {"frame": "round"}
        with self.assertRaisesRegex(rp.RenderError, "needs `file` or `capture`"):
            self.compose(panel)
        panel = watches_panel()
        panel["watches"]["play-phone"].pop()
        with self.assertRaisesRegex(rp.RenderError, "lists 2 watch screens; the panel takes three"):
            self.compose(panel)
        panel = watches_panel()
        del panel["watches"]["play-phone"]
        with self.assertRaisesRegex(rp.RenderError, "no watch screens for play-phone"):
            self.compose(panel)

    def test_a_caption_too_tall_for_the_watches_fails(self):
        caption = {"headline": ["Record", "from your", "wrist. Tile and", "watch face."], "accent": []}
        with self.assertRaisesRegex(rp.RenderError, "the three watches need .* shorten the caption"):
            self.compose(caption=caption)


class OpenerTest(unittest.TestCase):
    def compose(self, target="play-phone"):
        config = rp.load_config()
        panel = next(p for p in config["panels"] if p["id"] == "opener")
        captions = json.loads((HERE / "captions" / "en.json").read_text())
        caption = resolve_caption("opener", captions["opener"], [], {})
        return rp.compose(panel, target, config["targets"][target], caption, {}, None, {})

    def test_opens_the_listing(self):
        config = rp.load_config()
        opener = config["panels"][0]
        self.assertEqual((opener["id"], opener["kind"], opener["ground"]), ("opener", "opener", "ramp"))
        self.assertNotIn("crops", opener)

    def test_mark_wordmark_and_headline_without_a_capture(self):
        for target, W, H in (("play-phone", 1080, 1920), ("appstore-6.9", 1320, 2868)):
            svg, report = self.compose(target)
            self.assertNotIn("<image", svg)
            self.assertIn(f'<path d="{rp.mark_path()}"/>', svg)
            self.assertIn(f">{rp.WORDMARK}</text>", svg)
            self.assertIn("Together.", svg)
            x, y, w, h = report["mark"]
            self.assertEqual(x, round(rp.MARGIN * W / 1080))  # on the headline's margin
            self.assertEqual(h, round(rp.MARK_H * W))
            # The block sits a little above centre: more ground below it than above.
            self.assertGreater(H - y - h, y)
            self.assertEqual(set(report["contrast"]), {"headline", "mark", "wordmark"})
            self.assertGreaterEqual(min(report["contrast"].values()), 4.5)

    def test_mark_comes_from_the_app_icon(self):
        icon = (HERE.parent / "icon.svg").read_text()
        self.assertIn(f'd="{rp.mark_path()}"', icon)
        # MARK_BOX is the path's bounds: the bar from x 30, the bowl's arc to 58 + 21.
        self.assertTrue(rp.mark_path().startswith("M30 10 H44 V90"))
        self.assertEqual(rp.MARK_BOX, (30.0, 10.0, 79.0 - 30.0, 90.0 - 10.0))


class TargetsTest(unittest.TestCase):
    def test_missing_ios_captures_fail_without_the_flag(self):
        config = rp.load_config()
        given = {"play-phone": Path("/x")}
        with self.assertRaisesRegex(rp.RenderError, "no captures for appstore-6.9"):
            rp.resolve_dirs(config, given, list(config["targets"]), False)
        dirs = rp.resolve_dirs(config, given, list(config["targets"]), True)
        self.assertEqual(dirs["appstore-6.9"], Path("/x"))


@unittest.skipUnless(shutil.which("inkscape"), "needs Inkscape")
class RenderTest(unittest.TestCase):
    def test_renders_every_panel_as_store_png(self):
        with CaptureDir() as d, tempfile.TemporaryDirectory() as out:
            env = dict(os.environ)
            result = subprocess.run(
                ["bash", str(HERE / "gen-store-screenshots.sh"), "--captures", f"play-phone={d}",
                 "--appstore-from-android", "--out", out], capture_output=True, text=True, env=env)
            self.assertEqual(result.returncode, 0, result.stderr)
            files = sorted(p.relative_to(out).as_posix() for p in Path(out).rglob("*.png"))
            # Every rendered locale gets every panel set: each target's
            # listing, Play's variant B and the App Store's watch variant.
            config = rp.load_config()
            sets = list(rp.panel_sets(config, list(config["targets"])))
            expected = sorted(f"{locale}/{folder}/{i:02d}-{panel['id']}.png"
                              for locale in rp.default_locales(config)
                              for _, folder, panels in sets
                              for i, panel in enumerate(panels, 1))
            self.assertEqual(files, expected)
            self.assertIn("en/play-phone/05-wrist.png", files)
            self.assertIn("ja/play-phone/05-wrist.png", files)
            self.assertNotIn("en/play-phone-watch/04-watch.png", files)
            self.assertIn("en/appstore-6.9-watch/05-watch.png", files)
            self.assertIn("en/appstore-6.3/01-opener.png", files)
            self.assertIn("en/appstore-6.3/03-slowest-km.png", files)
            self.assertIn("en/play-phone-variant-b/03-slowest-km-alt.png", files)
            self.assertIn("ja/play-phone/01-opener.png", files)
            self.assertIn("::warning::appstore-6.9", result.stderr)


if __name__ == "__main__":
    unittest.main()
