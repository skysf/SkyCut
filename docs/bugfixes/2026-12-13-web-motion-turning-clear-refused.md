# 2026-12-13 A web-motion page that starts opaque and turns see-through later was refused

## Symptom

`set_motion` (and the Motion panel) refused a page whose first frames fill the whole picture and whose later ones are see-through, for
example a title card that fades out over the film at its end: "The written movie is not tagged as premultiplied alpha (alpha nil, almo false,
mode none, translucent frames true)." Nothing in the page is wrong, and nothing in that text tells an AI what to change.

Every release since the renderer exists (2026-11-17) has it. Nobody had reported it; it was found while adding HEVC (MCP-101), with a one-second
page that is opaque until 0.7 s and half clear afterwards.

## Root cause

The ProRes 4444 encoder leaves the alpha channel out of a frame whose alpha is 255 everywhere, and the movie's format description is made
from the first frame. When see-through frames follow, the track gets a second description with alpha. SkyCut reads a movie's first
description, so it would have shown such a movie as opaque. The helper's own read-back noticed and refused the render.

The opposite order is fine: once a frame had alpha, the encoder keeps the channel for the opaque ones after it (tried both ways).

It stayed hidden because the opaque frames of real pages mostly have an alpha of 254, not 255: half-clear layers over an opaque fill round
down in WebKit's 8-bit blending. One 254 pixel in the first frame is enough to keep the channel. MCP-101 makes 254 count as opaque and stores it
as 255, which would have turned this rare refusal into a common one.

## Fix

- A movie that will have see-through frames has one corner pixel of its first frame stored at 254 at most (`WebMotionPixels.StoredAlpha.marked`,
  `FrameEncoder`): one level in one pixel, and the channel is there from the start.
- The renderer knows that only after the first see-through frame, so it then draws the page again from frame 0 (`FramePasses`).
- The read-back requires exactly one format description, with alpha when the movie was begun with it and without when not (`MovieReadBack`).

Asking the encoder for it doesn't work: `AlphaChannelMode` and `PreserveAlphaChannel` (VideoToolbox) both still give two descriptions.

## Verification

- `scripts/check-web-motion.sh`, group `format`: a page opaque until 0.5 s and half clear after becomes ProRes 4444 with one description,
  alpha 255 in its first and 128 in its last decoded frame, and the same frame hashes as the page drawn once.
- Reverse: without the marked pixel the same page is refused again ("The written movie changes its format on the way (2 descriptions).").
- The released renderer's code refuses the page with the text above.

## Lessons

- What a movie file says about itself may be settled by its first frame. A test page that is the same kind of picture from start to end never
  shows it: also test one that changes on the way, in both directions.
- Read all format descriptions of a track before trusting the first.
- The rules are in [web-motion renderer](../architecture/web-motion-renderer.md), section 8.
