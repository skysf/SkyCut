# 2026-12-12 The website's ?lang= sent readers of some articles to a page that doesn't exist

## Symptom

A link to an article with `?lang=` in a language the article isn't written in ended on the 404 page:

- `/en/guides/claude-code-vs-codex-for-video-editing/?lang=de` went to `/de/guides/claude-code-vs-codex-for-video-editing/`;
- `/en/guides/skycut-vs-descript/?lang=zh` went to `/zh/guides/skycut-vs-descript/`.

How it was found: while adding four site languages (task SITELANG1), by asking where every language's link goes. No visitor
reported it, and none of our own links used the parameter on an article.

## Root cause

- `applyLanguage()` in `website/src/language.js` swapped the language at the front of the address and kept the rest. That is
  right for a site page, which exists in every language, and wrong for an article, which exists in one to six of them.
- The articles in Traditional Chinese and Japanese had an exception of their own (`guideOnly`), added on 2026-11-11 because
  those two languages had no site pages. The general case, any article in any language it lacks, was not noticed then.
- `tests/language.test.mjs` used a made-up menu, so it could not know which pages exist.

## Fix

- The language menu in the page already holds the address of this page in every language it has. `applyLanguage()` now looks
  the target up there and goes to that address. An article without the wanted language has no entry, so the reader stays.
- The choice is still saved: it counts on the next visit to `skycut.app/`.
- The `guideOnly` exception is gone, because the menu answers for every page.

## Verification

- The old script run on the old build: both addresses above lead to a file the build doesn't have. The new one stays.
- `tests/language.test.mjs` builds its menus from the real pages. Its test "?lang= follows an article only into a language it
  is written in" covers an article in six languages and one in three, the hub and the 404 page.
- Reverse check: make the article's menu list languages it lacks, and that test and the menu test turn red.

## Lessons

- **An address in another language is looked up, never put together.** Only the page knows which languages it has. The rule is
  in [SkyCut 官网](../architecture/skycut-website.md#languages).
- **A test that invents the page can't see a missing page.** Render the real one.
