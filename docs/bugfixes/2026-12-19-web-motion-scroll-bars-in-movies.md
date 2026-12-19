# 2026-12-19 A web motion a few pixels taller than its frame had scroll bars in its movie on a Mac with a mouse

## Symptom

`scripts/check-web-motion.sh` on GitHub's `macos-26` runner (an Apple virtual machine) failed four checks of the `parts` group that pass
on the M1. An opaque page was taken for see-through: a range with clear frames went into its movie instead of being refused, a composite
of it couldn't be drawn again, and a receipt listed all 24 frames as see-through.

The same happens to a person. With System Settings › Appearance › "Show scroll bars: Always" (measured on the M1; macOS's default, "based
on mouse or trackpad", gives a mouse the same bars, not tried here), a page a few pixels taller than its frame came out laid out 17 px
narrower, with a scroll bar in the movie and its ground no longer reaching the edges. An opaque page became ProRes 4444, several times the size, instead of HEVC. The page itself was fine, and the same page
rendered on a Mac with only a trackpad was right, so nothing pointed at the Mac.

## Root cause

1. macOS has two kinds of scroll bars. The overlay kind lies over the content and takes no room; the legacy kind takes room and is always
   there. Unless the person chose one, macOS picks by the pointing device: the overlay kind for a trackpad, the legacy kind for a mouse.
   GitHub's virtual Macs get the legacy kind too, with nothing chosen: there `NSScroller.preferredScrollerStyle` says overlay when a
   process starts and legacy within 3 s (asking once at the start misleads). WebKit passes the kind on to its pages.
2. The helper said nothing about scroll bars, so a page's layout and its pixels depended on the Mac's input devices.
3. It takes very little for a page to be larger than its frame. The `parts` page has a canvas as its whole ground and no
   `overflow: hidden`; an inline canvas sits on a text baseline, and the gap below it makes the page 4 px too tall. The pages of the
   other groups whose pictures are compared have `overflow: hidden` or fit their frame, so only this group failed; and on a laptop without
   a mouse nothing did.

The first suspicion was the virtual machine's graphics (an opaque pixel read as 253). It was wrong. The M1 gave the runner's four
failures word for word once the helper was started with `-AppleShowScrollBars Always`, which changes that one process and no setting.

## Fix

`ScrollBars.pinToOverlay` (`Sources/SrtFlowWebMotion/ScrollBars.swift`), called in the helper's `main.swift` before the first web view:
`AppleShowScrollBars` = `WhenScrolling` in the process's argument domain, which outranks the person's setting inside the helper and is
never written anywhere. No frame shows the overlay kind, also while a page scrolls its window or a list.

The alternative, hiding scroll bars with a style of SkyCut's own in every page, would have changed pages that style theirs on purpose
(a drawn browser window), and the pixels of movies that were right. With the pin, a Mac with a trackpad draws the same frames as before.
A page drawn on a Mac with legacy bars may differ when it is drawn again, without the bar, also one that showed the system's bars on
purpose. The renderer's version stays 3 all the same: a new one would have thrown away every rendered movie for those few.

## Verification

- `scripts/check-web-motion.sh`, group `bars` (new): a page a few pixels taller than its frame and one that scrolls its window draw the
  frames they draw with their bars switched off in their own CSS, opaque and in HEVC, as the Mac is set and under a helper started with
  "Always". Without the pin the two "Always" cases are red on the M1 (12 of 12 frames differ, all see-through).
- Six pages (too tall, scrolling a list, scrolling the window, each also with its bars hidden) under three settings: on this Mac the
  frames' hashes are the same before and after the fix.
- On GitHub's runner (run 50435559109) the helper without the pin lays the too-tall page out 303 px wide: 12 of 12 frames see-through,
  ProRes 4444. With it: 320 px, none, HEVC. The whole check is green there (321 checks; 21 more need WebGPU and say they didn't run).
- The whole `parts` group is green on the M1 under a helper told to always show bars.
- `checks/web-motion-wiring.sh` pins that the helper calls the pin before it runs.

## Lessons

- A movie must not depend on the Mac that draws it: not on its displays ([backing scale](2026-12-05-web-motion-mixed-display-scales.md)),
  its input devices or its settings. The rule and the pins are in [web-motion renderer](../architecture/web-motion-renderer.md), section 10.
- A runner that differs from the developer's Mac is a user's Mac, too. Find what differs before calling a check wrong for it.
- A check page that carries the usual `overflow: hidden` can't find what its absence does; the pages an AI writes often leave it out.
