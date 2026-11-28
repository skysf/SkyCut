# 2026-11-29 Stacked blur covers stall export before the first frame

## Symptom

A 9.667-second screen recording with 20 blur covers, up to 18 active together, stayed at 0% on SkyCut 0.18.74.
The quick-review export used 1920 × 1080, 24 fps, high-quality hardware encoding and disabled subtitle burn-in.
After 105 seconds FFmpeg had reported no video frames and written zero bytes. A copy with solid rectangles at
the same times and positions completed.

## Root cause

Each cover splits the composited picture into a direct input to an overlay and a cropped, blurred input to the same
overlay. FFmpeg 8.1 visits filters of equal priority in declaration order. With the split declared first, the direct
branch could wake the preceding cover before the crop branch requested the same frame. The second request woke
the preceding cover again. Chaining covers multiplied that work while the source was still decoding the trim
before its first visible frame. Even covers whose time windows opened later participated in scheduling.

A single output request on a 20-cover test graph with no input frames or EOF delivered triggered 3,145,733 filter
activations in FFmpeg 8.1. Declaring each crop branch first reduced the count to 87. In the full-length export,
the filter thread spent 67 of 69 samples in `ff_filter_graph_run_once` while the main thread waited.

## Fix

`VideoEditCoverExport.steps` declares the crop and effect before their supplying split. Both branches can then
request the split before it runs. Existing labels feed the same pixels, timestamps and cover order into each overlay.
Blur and mosaic share this code.

## Verification

- The same 20-cover recording first reported a hardware-encoded frame at 3.6 seconds and finished in 14.3 seconds
  with the reordered graph. The solid rectangle control took 11.7 seconds. Times start at FFmpeg launch.
- Feeding the original cover chain the same lossless input pictures provided a frame-by-frame reference.
  All 232 frames matched the reordered graph in both raw pixel checksum and presentation timestamp.
- `scripts/check-cover-export.sh` includes a 320 × 180 checkerboard trimmed 14 seconds into its source. It exports
  one second at 24 fps with one blur visible at the start and all 20 visible at the end. The original declarations
  hit the 15-second deadline. With the crop branch declared first, all 100 cover checks passed, including the
  decoded frame count and checker contrast in every cover on the first and last frames.

## Lessons

Use a trimmed input in stacked-cover regression tests so the graph has to request a picture before one is ready.
The [cover export contract](../architecture/cover-blur-mosaic.md) records the declaration order alongside the frame-window rule.
