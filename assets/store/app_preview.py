#!/usr/bin/env python3
"""Cut, frame and caption the App Preview / promo video (issue #1461).

Input: a screen recording of apps/<app>/integration_test/store/
app_preview_capture.dart, the suite's marks.json (each scene's start in
seconds after it printed THREKIR_PREVIEW_READY) and recording.json (how many
seconds after READY the recorder started, from record-preview.sh).

The plan (preview/plan.json) takes a window from each scene, in order, and
puts that locale's caption (preview/captions/<locale>.json) over it. Every
function but main() is pure, so test_app_preview.py checks the timings, the
filter graph and the spec checks without ffmpeg.

  python3 assets/store/app_preview.py --video rec.mp4 --marks marks.json \
      --recording recording.json --target appstore --locale en --out out.mp4

Specs, read 2026-11-30 (decisions § 2668):
  App Store: App Preview specifications (App Store Connect Help): 886 x 1920
  portrait for every Face ID / Dynamic Island iPhone, 15 to 30 s, at most
  30 fps, H.264 up to High Profile 4.0 at 10-12 Mbps, stereo 256 kbps AAC at
  44.1 or 48 kHz, at most 500 MB, .mov/.m4v/.mp4.
  Play: a YouTube URL (Play Console Help, "Add preview assets"); no fixed
  size or length, portrait accepted, only the first 30 s autoplay. Play takes
  the 1080 x 1920 master under the same 30 s cap.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from dataclasses import dataclass

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))

TARGETS = {
    "appstore": {"width": 886, "height": 1920},
    "play": {"width": 1080, "height": 1920},
}
FPS = 30
MIN_S, MAX_S = 15.0, 30.0
MAX_BYTES = 500 * 1000 * 1000
BACKGROUND = "0x0f1115"

FONTS = {
    "default": os.path.join(REPO, "packages/ui_kit/fonts/Manrope-ExtraBold.ttf"),
    "ja": os.path.join(HERE, "fonts/NotoSansJPPanels-ExtraBold.otf"),
}


class PreviewError(Exception):
    pass


@dataclass(frozen=True)
class Segment:
    scene: str
    start: float  # seconds into the recording
    length: float
    caption: str


def load_json(path: str):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def plan_segments(plan: dict, marks: dict, offset: float, captions: dict) -> list[Segment]:
    """Map each planned scene to a window of the recording.

    `marks` are seconds after READY; the recording started `offset` seconds
    after READY, so a scene starts at mark - offset in the footage. A window
    takes `skip` seconds off the scene's start and is clipped to the scene's
    end (the next mark), so a short scene never bleeds into the next one.
    """
    order = [s["scene"] for s in plan["scenes"]]
    for name in order + ["end"]:
        if name not in marks:
            raise PreviewError(f"marks.json has no '{name}' mark")
    ends = {name: marks[nxt] for name, nxt in zip(order, order[1:] + ["end"])}
    segments = []
    for spec in plan["scenes"]:
        name = spec["scene"]
        if name not in captions:
            raise PreviewError(f"the captions have no line for scene '{name}'")
        start = marks[name] + spec.get("skip", 0.0) - offset
        if start < 0:
            raise PreviewError(
                f"scene '{name}' starts {-start:.2f} s before the recording did")
        room = ends[name] - offset - start
        length = min(spec["take"], room)
        if length < spec.get("min", 1.0):
            raise PreviewError(
                f"scene '{name}' has {room:.2f} s of footage, under its {spec.get('min', 1.0)} s minimum")
        segments.append(Segment(name, round(start, 3), round(length, 3), captions[name]))
    total = sum(s.length for s in segments)
    if not MIN_S <= total <= MAX_S:
        raise PreviewError(f"the cut runs {total:.2f} s; the App Store takes {MIN_S:.0f} to {MAX_S:.0f} s")
    return segments


def caption_windows(segments: list[Segment]) -> list[tuple[float, float, str]]:
    """Where each caption sits on the output timeline."""
    windows, t = [], 0.0
    for s in segments:
        windows.append((round(t, 3), round(t + s.length, 3), s.caption))
        t += s.length
    return windows


def font_for(locale: str) -> str:
    return FONTS["ja"] if locale == "ja" else FONTS["default"]


def filter_graph(segments: list[Segment], target: str, caption_files: list[str],
                 fontfile: str) -> str:
    """The ffmpeg -filter_complex: trim each window, join them, fit the
    footage inside the target frame over the brand background with room for
    the caption band, and burn each caption in for its window.

    Captions are read from files (`textfile=`), so no caption text is ever
    escaped into the graph.
    """
    if len(caption_files) != len(segments):
        raise PreviewError("one caption file per segment")
    w, h = TARGETS[target]["width"], TARGETS[target]["height"]
    band = round(h * 0.16)  # caption band above the footage
    fit_h = h - band
    parts = []
    for i, s in enumerate(segments):
        parts.append(
            f"[0:v]trim=start={s.start}:duration={s.length},setpts=PTS-STARTPTS,"
            f"fps={FPS}[v{i}]")
    joined = "".join(f"[v{i}]" for i in range(len(segments)))
    parts.append(f"{joined}concat=n={len(segments)}:v=1:a=0[cat]")
    parts.append(
        f"[cat]scale={w}:{fit_h}:force_original_aspect_ratio=decrease,"
        f"pad={w}:{h}:(ow-iw)/2:{band}+({fit_h}-ih)/2:color={BACKGROUND},"
        f"setsar=1[framed]")
    size = round(w * 0.058)
    last = "framed"
    for i, ((a, b, _), path) in enumerate(zip(caption_windows(segments), caption_files)):
        out = f"c{i}"
        parts.append(
            f"[{last}]drawtext=fontfile='{fontfile}':textfile='{path}':"
            f"fontcolor=white:fontsize={size}:line_spacing={round(size * 0.25)}:"
            f"x=(w-text_w)/2:y=({band}-text_h)/2:enable='between(t,{a},{b})'[{out}]")
        last = out
    parts.append(f"[{last}]format=yuv420p[vout]")
    return ";".join(parts)


def ffmpeg_args(video: str, graph: str, total: float, out: str) -> list[str]:
    """Encode to the App Store's H.264 / AAC spec. The footage has no sound,
    so the audio track is stereo silence: the spec lists a stereo track."""
    return [
        "ffmpeg", "-y", "-v", "error",
        "-i", video,
        "-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
        "-filter_complex", graph,
        "-map", "[vout]", "-map", "1:a",
        "-c:v", "libx264", "-profile:v", "high", "-level:v", "4.0",
        "-b:v", "11M", "-maxrate", "12M", "-bufsize", "24M", "-r", str(FPS),
        "-c:a", "aac", "-b:a", "256k", "-ar", "48000", "-ac", "2",
        "-t", f"{total:.3f}", "-movflags", "+faststart",
        out,
    ]


def _fps(rate: str) -> float:
    num, _, den = rate.partition("/")
    return float(num) / float(den or 1)


def check_spec(probe: dict, target: str, size_bytes: int) -> list[str]:
    """Problems with an encoded file, from `ffprobe -show_streams
    -show_format -of json`; empty when it meets the spec."""
    problems = []
    video = [s for s in probe.get("streams", []) if s.get("codec_type") == "video"]
    audio = [s for s in probe.get("streams", []) if s.get("codec_type") == "audio"]
    want = TARGETS[target]
    if len(video) != 1:
        return [f"{len(video)} video streams, want 1"]
    v = video[0]
    if (v.get("width"), v.get("height")) != (want["width"], want["height"]):
        problems.append(f"{v.get('width')}x{v.get('height')}, want {want['width']}x{want['height']}")
    if v.get("codec_name") != "h264":
        problems.append(f"video codec {v.get('codec_name')}, want h264")
    fps = _fps(v.get("avg_frame_rate", "0/1"))
    if not 0 < fps <= FPS + 0.01:
        problems.append(f"{fps:.2f} fps, want at most {FPS}")
    duration = float(probe.get("format", {}).get("duration", 0))
    if not MIN_S <= duration <= MAX_S:
        problems.append(f"{duration:.2f} s, want {MIN_S:.0f} to {MAX_S:.0f}")
    if len(audio) != 1:
        problems.append(f"{len(audio)} audio streams, want 1 stereo track")
    else:
        a = audio[0]
        if a.get("codec_name") != "aac" or a.get("channels") != 2:
            problems.append(f"audio {a.get('codec_name')} x{a.get('channels')}, want stereo AAC")
        if str(a.get("sample_rate")) not in ("44100", "48000"):
            problems.append(f"audio at {a.get('sample_rate')} Hz, want 44100 or 48000")
    if size_bytes > MAX_BYTES:
        problems.append(f"{size_bytes} bytes, over the 500 MB cap")
    return problems


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--video", required=True)
    ap.add_argument("--marks", required=True)
    ap.add_argument("--recording", required=True)
    ap.add_argument("--target", choices=sorted(TARGETS), required=True)
    ap.add_argument("--locale", default="en")
    ap.add_argument("--out", required=True)
    ap.add_argument("--plan", default=os.path.join(HERE, "preview/plan.json"))
    args = ap.parse_args(argv)

    captions = load_json(os.path.join(HERE, f"preview/captions/{args.locale}.json"))
    offset = float(load_json(args.recording)["offset_s"])
    try:
        segments = plan_segments(load_json(args.plan), load_json(args.marks), offset, captions)
    except PreviewError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    work = os.path.splitext(args.out)[0] + ".captions"
    os.makedirs(work, exist_ok=True)
    files = []
    for i, s in enumerate(segments):
        path = os.path.join(work, f"{i:02d}-{s.scene}.txt")
        with open(path, "w", encoding="utf-8") as f:
            f.write(s.caption)
        files.append(path)
    total = round(sum(s.length for s in segments), 3)
    graph = filter_graph(segments, args.target, files, font_for(args.locale))
    subprocess.run(ffmpeg_args(args.video, graph, total, args.out), check=True)

    probe = json.loads(subprocess.run(
        ["ffprobe", "-v", "error", "-show_streams", "-show_format", "-of", "json", args.out],
        check=True, capture_output=True, text=True).stdout)
    problems = check_spec(probe, args.target, os.path.getsize(args.out))
    if problems:
        for p in problems:
            print(f"error: {args.out}: {p}", file=sys.stderr)
        return 1
    print(f"{args.out}: {args.target} {total:.2f} s, meets the spec")
    return 0


if __name__ == "__main__":
    sys.exit(main())
