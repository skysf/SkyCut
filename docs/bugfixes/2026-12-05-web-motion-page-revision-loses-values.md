# 2026-12-05 Revising a web-motion page by clip_id lost its words, form and timing

## Symptom

In the MOT1 real-client test (2026-12-05), Codex placed its own opening-title page, looked at it and called `set_motion`
with `clip_id` and a revised `page` and nothing else. The render was refused (`no_blank_frames`): the page read its title,
font and colour from `MOTION_PARAMS` and got nothing. The same HTML passed once the parameters and timing were sent again.
A page that draws something without parameters renders, and then writes an empty form and the 3 s default over the clip.
The guide promised "With clip_id, omitted values stay". `clip_id` with `template` likewise replaced the clip's words and
timing with the template's defaults. Codex's review (CXMOT1) found it in the evidence.

## Root cause

`AIMotionRequest` started from the stored record only when the call passed neither `page` nor `template`. A `page` built a
fresh `WebMotionClipRecord` (no parameters, form or fonts, 3 s, hit 0, the canvas's geometry); a `template` took the
template's defaults. It was there since `set_motion` shipped (MCP-74, 2026-11-17). Parameter-only edits were tested and
kept everything, so the gap did not show; MOT1 made the AI's own page the first choice for openings, so revising a page by
`clip_id` became a common call.

## Fix

`Sources/SrtFlow/WebMotion/AIMotionRequest.swift`: with `clip_id`, a new `page` replaces only the page and clears the
template origin; values, form, fonts, name, timing and geometry stay. A `template` brings its page, form and fonts (they
describe its page); the clip's values (over the template's defaults), name and timing stay. Anything the call passes still
overrides. The guide's `placing` section says exactly this. The guide's first page example now draws its title, so
copying it passes the page checks.

## Verification

- `scripts/check-motion-placement.sh`, core group (`Actions.swift`): the guide's first page example renders and passes all
  six checks; `clip_id` with `page` alone keeps parameters, form, fonts, name, timing, geometry and start; one undo each.
- Official group (`Official.swift`, request level): `clip_id` with `template=official:word_collision` keeps the words,
  name and timing and brings the template's page and form.
- Reverse verification: with both old paths restored (a fresh record for `page`, the template's defaults for `template`),
  the core group failed the kept-values assertion (1 of 246) and the official group the template one (1 of 168);
  restored, 246 and 168 passed. These local runs used an uncommitted helper change for the developer Mac's WebKit backing
  scale problem (see the reverse-verification note in [web-motion renderer](../architecture/web-motion-renderer.md) §15).

## Lessons

"Omitted values stay" is implemented by starting from the stored record and overriding what the call passes, never by
building a new record. Test the edit paths a tool offers, not only the one the first caller used. The rule:
[web-motion renderer](../architecture/web-motion-renderer.md) §15.
