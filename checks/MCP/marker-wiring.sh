#!/usr/bin/env bash
# A section of scripts/check-mcp.sh (sourced by it, not run alone): the AI reads every marker the user can see, from one
# place. The pure values are in checks/MCP/MarkerSummaryChecks.swift; this scans the production wiring: get_timeline passes
# the selected marker and lists markers through AIMarkerSummary, edit_clip's reply takes the clip's markers from it, and no
# other AI file writes a markers key of its own (a second copy drifts: the per-clip one stayed clips-only when the ruler,
# texts, shapes and filters got markers).
# Rule: docs/architecture/clip-markers.md section 13; case: docs/bugfixes/2026-12-09-get-timeline-skipped-ruler-and-item-markers.md.

echo "==> Markers: get_timeline lists every marker the user can see, from AIMarkerSummary"
MARKER_FAILED=0
marker_fail() {
  echo "✗ $1" >&2
  MARKER_FAILED=1
}
if [ "$(grep -Fc 'selectedMarker: project.selectedMarkerRef' Sources/SrtFlow/AITimelineTools.swift || true)" -ne 1 ]; then
  marker_fail "Sources/SrtFlow/AITimelineTools.swift: get_timeline no longer passes the selected marker (selected goes missing)"
fi
if [ "$(grep -Fc 'AIMarkerSummary.list(state, ids: context.ids, selected: context.selectedMarker)' \
        Sources/SrtFlow/AITimelineSummary.swift || true)" -ne 1 ]; then
  marker_fail "Sources/SrtFlow/AITimelineSummary.swift: get_timeline must list markers through AIMarkerSummary.list"
fi
if [ "$(grep -Fc 'AIMarkerSummary.clip(clip)' Sources/SrtFlow/AIClipEditPlan.swift || true)" -ne 1 ]; then
  marker_fail "Sources/SrtFlow/AIClipEditPlan.swift: edit_clip's reply no longer shows the clip's markers from AIMarkerSummary"
fi
# Any AI file, subfolders too, writing a markers key as a subscript or a dictionary literal (a read with == is fine).
STRAY_MARKERS="$(find Sources/SrtFlow -name 'AI*.swift' -exec grep -El '\["markers"\][[:space:]]*=([^=]|$)|"markers"[[:space:]]*:' {} + \
  | grep -v -e '^Sources/SrtFlow/AITimelineSummary.swift$' -e '^Sources/SrtFlow/AIClipEditPlan.swift$' || true)"
if [ -n "${STRAY_MARKERS}" ]; then
  marker_fail "these AI files write a markers key on their own (build it in AIMarkerSummary): ${STRAY_MARKERS}"
fi
if [ "${MARKER_FAILED}" -ne 0 ]; then
  exit 1
fi
echo "   ✓ get_timeline's markers and edit_clip's reply come from AIMarkerSummary; the selected marker is passed"
