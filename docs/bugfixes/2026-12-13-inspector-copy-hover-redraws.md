# 2026-12-13 Crossing the copy buttons redrew the inspector

## Symptom

In the reviewer's invisible debug App, twelve changes of hover took 899 ms of process CPU
time with the new header and 381 ms with the old one (medians of three rounds).
Selection counts alone looked fine.

## Root cause

The inspector stored the hovered field. Crossing its buttons reevaluated the inspector
23 times and its playhead modifier another 23 times. The title also tried two font widths
on every selection, although only the confirmation needed the second width.

## Fix

Each button style owns hover and draws its own fill and icon. The copy receipt stays
in the inspector. The title measures a second width only while showing the receipt.

## Verification

The reviewer's trial of that arrangement measured 417 ms for the same twelve changes
and zero inspector evaluations. These are trial results. The real App smoke will repeat
the measurement on the branch. The new wiring check rejected the original inspector
state and passed with the button style. All 18 off-screen images matched byte for byte.

## Lessons

Measure a pointer crossing separately from a selection. Keep frequent feedback local to
the control that draws it, as in [inspector layout](../architecture/inspector-layout.md)
and the [preview performance checks](../architecture/preview-perf-ratchet.md).
