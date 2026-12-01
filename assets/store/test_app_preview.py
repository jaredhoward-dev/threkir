"""Tests for app_preview.py's pure steps: the cut plan, the filter graph and
the spec checks (issue #1461). No ffmpeg needed."""

import glob
import os
import unittest

import app_preview as ap
import font_metrics as fm

HERE = os.path.dirname(os.path.abspath(__file__))
PLAN = ap.load_json(os.path.join(HERE, "preview/plan.json"))
EN = ap.load_json(os.path.join(HERE, "preview/captions/en.json"))
# What the suite reports on a typical run: seconds after READY.
MARKS = {"idle": 5.0, "countdown": 8.1, "recording": 12.0, "summary": 26.4,
         "review": 32.0, "end": 44.0}


def probe(**over):
    video = {"codec_type": "video", "codec_name": "h264", "width": 886,
             "height": 1920, "avg_frame_rate": "30/1"}
    audio = {"codec_type": "audio", "codec_name": "aac", "channels": 2,
             "sample_rate": "48000"}
    video.update(over.get("video", {}))
    audio.update(over.get("audio", {}))
    streams = [video] + ([] if over.get("no_audio") else [audio])
    return {"streams": streams, "format": {"duration": over.get("duration", "26.0")}}


class PlanTest(unittest.TestCase):
    def test_windows_follow_the_marks_less_the_recorder_offset(self):
        segs = ap.plan_segments(PLAN, MARKS, 1.0, EN)
        self.assertEqual([s.scene for s in segs], [s["scene"] for s in PLAN["scenes"]])
        rec = next(s for s in segs if s.scene == "recording")
        self.assertAlmostEqual(rec.start, 12.0 + 0.5 - 1.0)
        self.assertAlmostEqual(rec.length, 9.0)

    def test_a_short_scene_is_clipped_at_the_next_mark(self):
        marks = dict(MARKS, recording=10.0)  # countdown only 1.9 s long
        segs = ap.plan_segments(PLAN, marks, 0.0, EN)
        cd = next(s for s in segs if s.scene == "countdown")
        self.assertAlmostEqual(cd.start + cd.length, 10.0)

    def test_a_scene_too_short_for_its_minimum_fails(self):
        with self.assertRaisesRegex(ap.PreviewError, "recording"):
            ap.plan_segments(PLAN, dict(MARKS, summary=15.0), 0.0, EN)

    def test_footage_before_the_recorder_started_fails(self):
        with self.assertRaisesRegex(ap.PreviewError, "before the recording"):
            ap.plan_segments(PLAN, MARKS, 6.0, EN)

    def test_a_missing_mark_fails(self):
        marks = {k: v for k, v in MARKS.items() if k != "end"}
        with self.assertRaisesRegex(ap.PreviewError, "'end'"):
            ap.plan_segments(PLAN, marks, 0.0, EN)

    def test_the_planned_cut_fits_the_app_store_window(self):
        total = sum(s["take"] for s in PLAN["scenes"])
        self.assertGreaterEqual(total, ap.MIN_S)
        self.assertLessEqual(total, ap.MAX_S)

    def test_a_cut_over_thirty_seconds_fails(self):
        long_plan = {"scenes": [dict(s, take=s["take"] * 2) for s in PLAN["scenes"]]}
        marks = {"idle": 0, "countdown": 10, "recording": 20, "summary": 40,
                 "review": 50, "end": 70}
        with self.assertRaisesRegex(ap.PreviewError, "30 s"):
            ap.plan_segments(long_plan, marks, 0.0, EN)

    def test_captions_sit_back_to_back_on_the_output_timeline(self):
        segs = ap.plan_segments(PLAN, MARKS, 1.0, EN)
        wins = ap.caption_windows(segs)
        self.assertEqual(wins[0][0], 0.0)
        for (_, b, _), (a, _, _) in zip(wins, wins[1:]):
            self.assertAlmostEqual(a, b)


class CaptionFilesTest(unittest.TestCase):
    def test_every_locale_captions_every_scene_and_fits_one_line(self):
        scenes = {s["scene"] for s in PLAN["scenes"]}
        files = glob.glob(os.path.join(HERE, "preview/captions/*.json"))
        self.assertEqual(len(files), 7)
        for path in files:
            caps = ap.load_json(path)
            self.assertEqual(set(caps), scenes, path)
            for text in caps.values():
                self.assertTrue(text.strip(), path)
                self.assertLessEqual(len(text), 36, (path, text))
                self.assertNotIn("\n", text)

    def test_every_caption_character_is_in_the_face_that_draws_it(self):
        # drawtext draws a caption in one face, with no fallback: Manrope,
        # or for ja the Noto Sans JP Panels subset, which holds only the
        # kanji the captions use (README, "Noto Sans JP Panels").
        faces = {"ja": fm.metrics(800, "Noto Sans JP Panels")}
        for fp in glob.glob(os.path.join(HERE, "preview/captions/*.json")):
            locale = os.path.basename(fp)[:-5]
            face = faces.get(locale) or fm.metrics(800)
            for text in ap.load_json(fp).values():
                missing = [c for c in text if not c.isspace() and ord(c) not in face.cmap]
                self.assertEqual(missing, [], (locale, text))

    def test_japanese_uses_the_japanese_face(self):
        self.assertTrue(ap.font_for("ja").endswith("NotoSansJPPanels-ExtraBold.otf"))
        self.assertTrue(ap.font_for("de").endswith("Manrope-ExtraBold.ttf"))
        for f in (ap.font_for("ja"), ap.font_for("en")):
            self.assertTrue(os.path.exists(f), f)


class FilterGraphTest(unittest.TestCase):
    def graph(self, target="appstore"):
        segs = ap.plan_segments(PLAN, MARKS, 1.0, EN)
        files = [f"/tmp/c{i}.txt" for i in range(len(segs))]
        return segs, ap.filter_graph(segs, target, files, "/f/Manrope.ttf")

    def test_each_window_is_trimmed_and_joined_in_order(self):
        segs, g = self.graph()
        for i, s in enumerate(segs):
            self.assertIn(f"trim=start={s.start}:duration={s.length}", g)
            self.assertIn(f"[v{i}]", g)
        self.assertIn(f"concat=n={len(segs)}:v=1:a=0", g)

    def test_the_frame_is_padded_to_the_exact_target(self):
        _, g = self.graph("appstore")
        self.assertIn("pad=886:1920:", g)
        _, g = self.graph("play")
        self.assertIn("pad=1080:1920:", g)

    def test_captions_come_from_files_and_are_timed(self):
        segs, g = self.graph()
        for i, (a, b, _) in enumerate(ap.caption_windows(segs)):
            self.assertIn(f"textfile='/tmp/c{i}.txt'", g)
            self.assertIn(f"enable='between(t,{a},{b})'", g)
        self.assertNotIn(EN["review"], g)
        self.assertTrue(g.endswith("format=yuv420p[vout]"))

    def test_encode_is_h264_high_40_with_stereo_aac(self):
        args = ap.ffmpeg_args("in.mp4", "g", 26.0, "out.mp4")
        joined = " ".join(args)
        for part in ("-c:v libx264", "-profile:v high", "-level:v 4.0", "-r 30",
                     "-c:a aac", "-b:a 256k", "-ac 2", "-t 26.000"):
            self.assertIn(part, joined)


class SpecTest(unittest.TestCase):
    def test_a_conforming_file_passes(self):
        self.assertEqual(ap.check_spec(probe(), "appstore", 30_000_000), [])

    def test_wrong_size_fps_duration_audio_and_bytes_are_named(self):
        bad = probe(video={"width": 1080, "avg_frame_rate": "60/1"},
                    audio={"channels": 1, "sample_rate": "22050"}, duration="12")
        problems = " | ".join(ap.check_spec(bad, "appstore", 600_000_000))
        for word in ("1080x1920", "60.00 fps", "12.00 s", "x1", "22050", "500 MB"):
            self.assertIn(word, problems)

    def test_a_missing_audio_track_fails(self):
        self.assertTrue(ap.check_spec(probe(no_audio=True), "appstore", 1))

    def test_play_takes_1080_by_1920(self):
        self.assertEqual(ap.check_spec(probe(video={"width": 1080}), "play", 1), [])


if __name__ == "__main__":
    unittest.main()
