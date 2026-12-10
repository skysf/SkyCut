#!/usr/bin/env bash
# One part of checks/sky-studio-wiring.sh: a voiceover batch cut back into its lines (2026-12-10, CXVO1 on PR #598).
#
# Not run alone: sky-studio-wiring.sh sources it (before its final gate) and shares fail.
# Where the cuts go is checked by scripts/check-sky-studio.sh (VoiceSeamChecks); this part pins the wiring the pure checks can't see:
# SkyStudioVoiceRender takes each line's words from the split (SkyStudioVoiceSplit.words(of:in:), matched by text). By time overlap
# the later line's first word, which the recognizer starts before the cut (it folds the pause into it), would also land in the
# earlier line's subtitles. And it tells the split whether the words are the voice model's exact times (only `.provider`):
# this Mac's transcription runs early, and the exact-time rules took a comma pause for the pause between lines (CXVO3, CXVO4).
# Why: docs/bugfixes/2026-12-10-voiceover-batch-cut-inside-words.md.

VOICE_RENDER="Sources/SrtFlow/SkyStudio/SkyStudioVoiceRender.swift"
if [ ! -f "${VOICE_RENDER}" ]; then
  fail "no ${VOICE_RENDER}: renamed? Update checks/sky-studio-wiring/voice-split.sh (an empty scan is a false green)"
else
  grep -qF 'SkyStudioVoiceSplit.words(of: slice, in: analysis.words)' "${VOICE_RENDER}" \
    || fail "${VOICE_RENDER} must take a line's words from the split (SkyStudioVoiceSplit.words(of:in:)), not by time"
  if grep -nE '\.words\.filter *\{[^}]*slice\.(start|end)' "${VOICE_RENDER}" | grep -vE '^[0-9]+:[[:space:]]*//' >/dev/null; then
    fail "${VOICE_RENDER} filters a slice's words by time again: the next line's first word leaks into the earlier line"
  fi
  { grep -qF 'let exact = timing == .provider' "${VOICE_RENDER}" && grep -qF 'exactTimes: exact' "${VOICE_RENDER}"; } \
    || fail "${VOICE_RENDER} must split with exactTimes only for the model's own word times (timing == .provider), never for this Mac's transcription"
fi
