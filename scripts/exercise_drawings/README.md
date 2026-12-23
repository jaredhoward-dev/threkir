# Exercise drawings: unchecked drafts

Pilot for issue #1692. **Nothing here is in the app.** Nobody qualified has checked these drawings, so they must not reach
a user until that is done and the owner agrees. The draft how-to text is on the issue and has the same status.

- `make.py` draws each movement from joint angles, with original poses and no traced artwork. The owner approved the style.
- `curl-up.svg`, `leg-swings-front-back.svg`, `leg-swings-side.svg` are its output: animated, with no fixed colours. The
  `#ff00a1` to `#ff00a5` fills stand for theme colours.
- `rep.json` is the size and render time of each.

`python3 make.py` needs Inkscape, ffmpeg and ImageMagick. It writes previews and frames beside itself, which git ignores.

Known to fix: in `curl-up`, the hand under the low back is hard to see.
