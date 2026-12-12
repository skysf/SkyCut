# 2026-12-12 On a phone, the website's open navigation lay over the language menu

## Symptom

Open the navigation (the three lines at the top right) on a phone, then tap the language button next to it. Both menus were
open, and the navigation covered most of the languages: at 390 px on `/en/`, a tap on seven of the eight went to a navigation link
instead. On a Japanese article all four languages were covered. Opening the language menu alone worked.

How it was found: Codex's review of PR #606 (finding 3). The fault was on the live site before that PR, with four languages.

## Root cause

- `website/src/main.js` closed the navigation on Escape and on a tap on one of its links, not when another menu opened.
- The two panels are positioned in the same place, and the navigation comes later in the page, so it lies on top.
- The checks opened one menu at a time.

## Fix

Opening the language menu closes the navigation and resets its `aria-expanded`. The other way round already worked: a tap outside
the language menu closes it.

## Verification

`scripts/check-legibility-browsers.mjs`, part 7, opens the navigation, then the languages, and asks for every language what a tap on
its middle would hit. It does so on every docs page, a privacy page and an article, in Chromium, WebKit and Firefox.
Without the fix all ten pages fail in Chromium.

## Lessons

**Check what a tap hits, not only that a menu is open.** Two menus that share a corner must close each other.
