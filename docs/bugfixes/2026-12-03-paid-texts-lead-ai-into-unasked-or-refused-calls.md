# 2026-12-03 Texts about paid steps led the AI into paid calls nobody asked for, or into calls SkyCut refused

## Symptom

Four review rounds of PR #580 (MCP-41, Codex CXE1–CXE4, 2026-12-02/03) each found a text the AI reads on its own and does what
it says, one branch further each time. Round 4 found: the tool list's `quote_token` ("submit unchanged with seam_review"); the
official film quote result, which listed `quote_only=false`, `quote_token` and `seam_review` but not the stable `idempotency_key`
a film submission requires, so following it was refused before the permission check; the retry after an official film failed
before sending ("call generate_media again without idempotency_key"); generate_media's `resolution` ("Upgrades need approval")
and the generate_media and upscale_clip cards ("Beyond the draft: needs_confirmation"), while full access starts such a job
without asking; voice design and MiniMax-version failures ("call again: it quotes the current price and asks the user again"),
a narration's fallback fee ("resume … to be asked again with the current price") and the recovery guide ("It never pays."),
while in full access with the standing voice consent those calls reserve and start at once; and notes that promised a quote
first for tools that price only as they start ("quoted again first", "add_voiceover quotes before it spends anything"). Each
could turn "what would it cost?" into a paid job, or "go ahead" into a refused call. Round 5 (CXE5) found the same class in round
4's own fixes and in older texts: a film suffix offering a new request after `not_found` or a charged `price_changed`, MiniMax-exists
receipts naming a paid reading, a film retry that quoted before saving its new render, upscale_clip's card promising a question,
a lost voice design said to be "not designed", and "narrate with a preset" as a fallback. Nothing reached a user: the PR was in review.

## Root cause

- Each text was written for the branch its author had in mind (ask mode, the ordinary generation) and reused where the code does
  something else: an official film needs a stable key and claims its quote with it; full access skips the draft question; the
  standing voice consent skips the fee question; a narration's fee question is cleared once Sky Studio accepts the order.
- What the code does lives in the gates (`SkyStudioOfficialGenerateTool`'s entry, `SkyStudioJobGate.decide` / `voiceOneTime`,
  `SkyStudioOfficialPrepared.claim`), far from the texts, and nothing compared the two.
- Every review round fixed the instance it was shown, so the next round found the same class elsewhere (round 2: the quote
  results; round 3: the official film's quote and every money section; round 4: keys, retries, parameters, cards, voice steps).
- The quote-result guard counted its sentence anywhere in a file, a comment included.

## Fix

- Official film: the quote result and the submit-without-token error name every key (`SkyStudioOfficialGenerateTool.swift`);
  every way on after a film job did not go through (nothing sent, a balance refusal before admission, a refund-proven failure, a
  retired key) is a new quote, seam review and key (`SkyStudioGenerationRun.newRequest(film:)`, `SkyStudioOfficialRecovery`), and
  too large together saves the changed render in the production plan first (`SkyStudioReferenceFitFailure.togetherNextStep`); a
  refused character, price change or not_found keeps main's step (the order may be charged); `quote_token` is only for a shot the
  user asked to be made.
- Paid parameters and cards say when a question comes: `resolution`, `quality`, the generate_media card; upscale_clip's card says
  it cannot be priced without starting it.
- Voice steps that did not happen come from one place, `SkyStudioVoiceRetryWords`: a price-only question is answered from
  `credits_now` / `one_time` (or said to need a start), a new call only on the user's go-ahead, and what that call does in each
  mode; a restart's step makes no claim about a cleared fee question and never offers `skip_one_time`; the MiniMax-exists message
  and receipts name no call (that step cost nothing; reading is paid); a design whose outcome was lost keeps its order and says not
  to design it again (`designPending`); add_voiceover's card scopes `resume=recovery_file` to a failed narration.
- The recovery guide says what a plain resume can pay for; list_voices and the mixed-models note no longer promise a quote;
  neither voice library topic sends the AI to narrate with a preset; manage_characters' overview points at its spending section.

## Verification

- `checks/MCP/RecipePaidRetryChecks.swift` checks the class over the tool list, the guide, film_contract and the App's sources
  read without comments (`checks/MCP/SwiftSourceText.swift`, which the quote-result count now uses too): 12,208 MCP checks pass.
- `scripts/check-voice-recovery.sh` runs it with real App objects: an official film stopped before it was sent
  (`OfficialFilmRunChecks`), a design, a first MiniMax version and a narration's fee each refused for its price
  (`LibraryOrderChecks`, `LibraryChecks`, `FallbackFeeChecks`) and a design followed after a restart (`LibraryRestartChecks`).
  `scripts/check-sky-studio.sh` covers the film's too-large-together step (`ReferenceTotalChecks`).
- Reverse runs, each file restored byte for byte afterwards: thirteen sabotages (each old text back, the character quote's stop
  moved into a comment) turned exactly 22 of 12,214 MCP checks red; four voice steps and the film's retry set back turned
  exactly those 5 voice recovery checks red; the film's too-large-together step set back to the ordinary one turned exactly 1
  of 9,139 Sky Studio checks red, and the run calling it without the film flag turned `checks/sky-studio-wiring.sh` red. Round 5's
  pins and its lost-design scenario (`LibraryOrderChecks`) were reverse-run the same way.

## Lessons

- A text that sends the AI to a paid call is part of that tool's contract: write it from the gate's code for every branch
  (permission mode, standing consent, film or ordinary, before or after a restart) and say what the call does, not what it does in
  one mode.
- A price-only question is answered from what a result already holds, or said to need a start; never "call again to see the price".
- When one such text is found, sweep the whole class (tool list, guide, results, errors, retries, recovery) and guard the rule, not
  the sentence; guards that read sources must skip comments.
- The rules: [MCP guide](../architecture/mcp-guide.md) item 20, [voice library](../architecture/voice-library.md) section 10 item 5,
  [official film](../architecture/official-film.md) step 4, [Sky Studio jobs](../architecture/sky-studio-jobs.md) "Every job that
  uploads says it".
