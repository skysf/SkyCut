# 2026-12-12 The website's homepage cut text off at the right edge of small phones

## Symptom

On a phone 320 px wide, parts of the homepage ran past the page's column in all four languages. `main` clips what leaves it,
so the part beyond the screen could not be read or scrolled to:

| Language | 320 px | 360 px |
| --- | --- | --- |
| Spanish | the last hero badge 48 px past the column, the sign-up text 44 px | the badge 8 px, the sign-up text 4 px |
| German | the sign-up text up to 25 px, the hero badge 16 px | fits |
| English | the sign-up text up to 22 px | fits |
| Simplified Chinese | the sign-up button 3 px | fits |

The column ends 20 px before the screen does, so everything above 20 px was cut. At 390 px all four fit.

How it was found: the four languages added in task SITELANG1 have longer words, and the same two places broke in them at
360 and 390 px.

## Root cause

Grid and flex items don't get narrower than their widest unbreakable content (`min-width:auto`). Two places had such content:

- **The sign-up form.** Its button label doesn't wrap. The label's width became the form's, and all the form's text wrapped to
  that width instead of the phone's.
- **The hero.** Its one column on a phone was `1fr`, which is `minmax(auto,1fr)`. The row of three badges doesn't wrap, so a
  long badge widened the whole column. The row also had no way to wrap.

Nothing measured it: the browser check looked at font sizes, and the widths checked by eye were 390 px and up.

## Fix

- `website/src/styles/home.css`: `.signup-form {min-width:0;}`; the hero's phone column is `minmax(0,1fr)`; at 380 px and below
  the badges sit closer together, and a row that still doesn't fit wraps.
- `website/src/styles/pricing.css`: at 380 px and below the yearly price is a little smaller and its saving may hyphenate.
- The new languages needed two more: the Turkish headline may wrap, and the header's download button gives way at 700 px and
  below (the hero has the same button).

## Verification

- `scripts/check-legibility-browsers.mjs` now opens the home page and the docs page of every language at 320, 360 and 390 px
  and lists text past the column. It also checks at 1024 and 1440 px that the headline leaves the 3D scene its width.
- On the site as it was before this change, the new check fails in five places: the five cells of the table above that don't
  say "fits".
- Reverse check on the new site: without the form's rule and the Turkish headline's, 15 of the 146 checks fail. With them all
  pass.

## Lessons

- **A column that holds text is `minmax(0,1fr)`, and an item with a label that doesn't wrap needs `min-width:0`.** Otherwise the
  longest word of some language sets the page's width.
- **Look at the narrowest phone in every language**, not at one width in one language. The script does it now; the rule is in
  [SkyCut 官网](../architecture/skycut-website.md#languages).
