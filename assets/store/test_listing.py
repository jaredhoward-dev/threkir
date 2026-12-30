"""Tests for the store listing text check (check_listing.py).

  python3 -m unittest discover -s assets/store -p 'test_*.py' -v
"""
from __future__ import annotations

import copy
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import check_listing as cl  # noqa: E402


def en() -> dict:
    return json.loads((HERE / "listing" / "en.json").read_text())


class ListingTest(unittest.TestCase):
    def test_shipped_listing_passes(self):
        self.assertEqual(cl.check_all(), [])

    def test_every_shipped_locale_has_listing_and_captions(self):
        for locale in cl.SHIPPED_LOCALES:
            self.assertTrue((HERE / "listing" / f"{locale}.json").is_file(), locale)
            self.assertTrue((HERE / "captions" / f"{locale}.json").is_file(), locale)

    def test_limits_follow_the_store_docs(self):
        self.assertEqual(cl.LIMITS[("app_store", "name")], (30, "chars"))
        self.assertEqual(cl.LIMITS[("app_store", "subtitle")], (30, "chars"))
        self.assertEqual(cl.LIMITS[("app_store", "keywords")], (100, "bytes"))
        self.assertEqual(cl.LIMITS[("app_store", "promotional_text")], (170, "chars"))
        self.assertEqual(cl.LIMITS[("app_store", "description")], (4000, "chars"))
        self.assertEqual(cl.LIMITS[("play", "title")], (30, "chars"))
        self.assertEqual(cl.LIMITS[("play", "short_description")], (80, "chars"))
        self.assertEqual(cl.LIMITS[("play", "full_description")], (4000, "chars"))

    def test_over_limit_fails(self):
        d = en()
        d["app_store"]["name"] = "Threkir: Run Plans, Coach & Splits"
        d["play"]["short_description"] = "x" * 81
        d["play"]["full_description"] = ["y" * 2000, "z" * 2000]
        problems = cl.check_locale("en", d)
        self.assertTrue(any("app_store.name is 34 chars" in p for p in problems), problems)
        self.assertTrue(any("short_description is 81 chars" in p for p in problems), problems)
        # Paragraphs are joined by a blank line, which counts.
        self.assertTrue(any("full_description is 4002 chars" in p for p in problems), problems)

    def test_keywords_count_bytes_not_characters(self):
        d = en()
        d["app_store"]["keywords"] = ",".join(["ランニング"] * 7)  # 41 chars, 111 bytes
        problems = cl.check_locale("ja", d)
        self.assertTrue(any("111 bytes" in p for p in problems), problems)

    def test_keyword_rules(self):
        d = en()
        d["app_store"]["keywords"] = "running, pace,5k,threkir run,pace"
        problems = "\n".join(cl.check_locale("en", d))
        self.assertIn("' pace' has spaces", problems)
        self.assertIn("'5k' is two characters", problems)
        self.assertIn("repeats the app name", problems)
        self.assertIn("repeated keywords ['pace']", problems)

    def test_other_platform_and_apps_fail(self):
        d = en()
        d["app_store"]["description"] = d["app_store"]["description"] + ["Syncs with Health Connect."]
        d["play"]["full_description"] = d["play"]["full_description"] + ["Works with Apple Watch and Strava."]
        problems = "\n".join(cl.check_locale("en", d))
        self.assertIn("app_store.description names another store's platform", problems)
        self.assertIn("play.full_description names another store's platform", problems)
        self.assertIn("play.full_description names another app", problems)

    def test_platform_and_app_names_match_whole_words_only(self):
        d = en()
        d["play"]["full_description"] = d["play"]["full_description"] + ["Ejercicios, servicios y anuncios: bipolar no, polaridad no."]
        problems = "\n".join(cl.check_locale("en", d))
        self.assertNotIn("names another store's platform", problems)
        self.assertNotIn("names another app", problems)

    def test_claims_the_product_cannot_back_fail(self):
        d = en()
        d["app_store"]["promotional_text"] = "Unlimited coaching for every runner."
        d["play"]["full_description"] = d["play"]["full_description"] + ["See your true pace."]
        problems = "\n".join(cl.check_locale("en", d))
        self.assertIn("promotional_text makes a claim", problems)
        self.assertIn("full_description makes a claim", problems)

    def test_pro_paragraph_leads_with_the_plan(self):
        self.assertEqual(set(cl.PRO_LEAD), set(cl.SHIPPED_LOCALES))
        d = en()
        d["play"]["full_description"][-1] = (
            "Every screen is open to every runner. An optional Pro subscription raises the "
            "coach's daily message limit and adjusts your race plan.")
        d["app_store"]["description"] = [p for p in d["app_store"]["description"] if "Threkir Pro" not in p]
        problems = "\n".join(cl.check_locale("en", d))
        self.assertIn("play.full_description sells Pro on the coach before the plan", problems)
        self.assertIn("app_store.description never says what Pro adds", problems)
        d = en()
        d["play"]["full_description"][-1] = "An optional Pro subscription raises the coach's daily message limit."
        self.assertIn("sells Pro without naming the plan", "\n".join(cl.check_locale("en", d)))

    def test_short_fields_take_the_caption_store_rules(self):
        d = en()
        d["play"]["title"] = "Threkir: Best Free Run App"
        problems = "\n".join(cl.check_locale("en", d))
        self.assertIn("play.title uses 'free'", problems)
        self.assertIn("play.title uses 'best'", problems)

    def test_wear_features_read_from_the_manifest(self):
        self.assertEqual(cl.wear_features(), ["tile", "complication"])

    def test_play_description_must_name_each_wear_feature(self):
        d = en()
        d["play"]["full_description"] = [p for p in d["play"]["full_description"] if "Wear OS" not in p]
        problems = cl.check_locale("en", d, ["tile", "complication"])
        self.assertEqual(len([p for p in problems if "Wear app ships" in p]), 2, problems)
        self.assertEqual([p for p in cl.check_locale("en", d, []) if "Wear app ships" in p], [])

    def test_every_locale_names_wear_features_in_its_own_language(self):
        for _, (_, words) in cl.WEAR_FEATURES.items():
            self.assertEqual(set(words), set(cl.SHIPPED_LOCALES))

    def test_missing_field_and_locale_fail(self):
        d = en()
        del d["play"]["short_description"]
        self.assertTrue(any("play has fields" in p for p in cl.check_locale("en", d)))
        with tempfile.TemporaryDirectory() as tmp:
            listing = Path(tmp) / "listing"
            shutil.copytree(HERE / "listing", listing)
            (listing / "fr.json").unlink()
            (listing / "it.json").write_text(json.dumps(copy.deepcopy(en())))
            problems = "\n".join(cl.check_all(listing, HERE / "captions"))
            self.assertIn("no fr.json", problems)
            self.assertIn("it.json is not a shipped locale", problems)


if __name__ == "__main__":
    unittest.main()
