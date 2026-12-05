# 2026-12-05 Qwen Angles moved to a new endpoint: SkyCut still offered and explained the old camera stops

## Symptom

fal retired the LoRA edit endpoint Sky Studio ran `qwen-angles` (`generate_media kind=image operation=camera_angle`) on, and
Sky Studio moved the model to fal's `qwen-image-edit-2511-multiple-angles` (a Sky Studio PR, live before this app ships).
The new endpoint has other camera stops, and its `/models` record changes `params.camera_angle`: tilt becomes −30 / 0 / 30 / 60
(was −45 / 0 / 45); zoom becomes −1 / 0 / 1 (was −1 / 0 / 1 / 2) and means the absolute shot distance (wide shot, medium
shot, close-up) instead of a step from the source's framing; every move is one provider call (±135° no longer two).
Against the new catalog, SkyCut 0.18.79 and earlier:

- offer tilt ±45 and zoom 2 in `generate_media`'s schema but refuse them before any quote, because the chosen model no longer
  publishes them ("camera_angle.tilt is not offered by this model"). Sky Studio still accepts and maps the old stops (tilt
  45 → 60, −45 → −30, zoom 2 → 1) for other callers, such as an open web page or a card's stored settings; these versions never
  send them;
- refuse tilt 30 and 60 themselves (not in their own list), so no tilt but 0 is left;
- describe zoom as "in steps": an AI that leaves zoom out on a headshot expects the framing to stay, but 0 now asks for a
  medium shot and re-frames the headshot wider, to half body;
- tell the AI in the guide that "a rotation of 135 or -135 degrees runs as two steps on Sky Studio";
- write "zoom 0" in the approval summary (the approval question's line), which reads as "no zoom" while it asks for a medium
  shot.

## Root cause

The stops and what they mean are the provider's, but SkyCut writes them down: in the parser `SkyStudioCameraAngle` (the
local check before any quote), in `generate_media`'s schema (what the AI is offered, which has to be static), in the guide's
`kinds` section (what they mean) and, for zoom, in the approval summary. `SkyStudioImageOperation.problem` also checks the
chosen model's published stops, but it can only narrow the parser's list, never widen it. So a provider change on Sky
Studio's side needs a SkyCut release.

The checks pinned the schema to the parser and validated every parser stop against the catalog fixture (the parser's stops
had to be a subset of the catalog's), but nothing required the catalog's stops to be the parser's: a stop the catalog added
would have stayed unreachable with every check green. And zoom kept its values while its meaning changed (relative steps
became an absolute distance), which no value check sees: only the words carry it.

## Fix

- `SkyStudioCameraAngle` (`Sources/SrtFlow/SkyStudio/SkyStudioImageOperation.swift`): tilts −30 / 0 / 30 / 60, zooms −1 / 0 / 1;
  `tiltWords` and `distanceWords` name each stop. A refused tilt or zoom says what the stops mean ("camera_angle.zoom must be
  one of: -1, 0, 1. The shot distance, not a step from the source's framing: -1 wide shot, 0 medium shot, 1 close-up."): an
  MCP client may keep the old tool list after an update until it reconnects
  ([MCP discovery](../architecture/mcp-discovery.md)), so an AI can still send tilt 45 or zoom 2 and then reads the new
  meaning only in that refusal. The old stops are refused, not mapped: mapping is Sky Studio's answer for callers it cannot
  update (an open web page, a card's stored settings); SkyCut offers and sends only what the catalog lists.
- `generate_media`'s schema (`Sources/SrtFlowMCPKit/MCPGenerationTools.swift`): the new enums and the note "Rotate/tilt in
  degrees; zoom is shot distance: -1 wide, 0 medium, 1 close-up." (the card is unchanged).
- The guide (`Sources/SrtFlowMCPKit/MCPGuideMediaTopics.swift`, generate_media's `kinds`): rotate turns the camera around the
  subject (positive to the viewer's right, ±180 behind), the four tilts, zoom as the absolute distance with the headshot hint
  (0, also when zoom is left out, re-frames a headshot wider; a headshot that should stay one needs 1), "Sky Studio makes one
  provider call per move, including ±135°; the quote shows the price"; the section's contents line names camera_angle values;
  the example spells out all three axes.
- The approval summary (`SkyStudioGeneration.summary`; only the approval question shows it):
  "Qwen Angles · rotate 45, tilt 30, zoom 0 (medium shot) · 16:9 · 1K".
- generate_media's `fields` in the guide now come in two sections, `fields` (4,464 UTF-16 units) and `fields_2` (70, only
  `web_url`): main sat at 4,495 of the 4,500 one section holds, and the note adds 39 and the stops 1. The split is automatic
  by design ([MCP guide](../architecture/mcp-guide.md) item 15). A note short enough to avoid it (42 characters at most, with
  no margin left) could not say what each zoom stop is, so the clearer note won.
- The catalog fixture's `qwen-angles` record (`checks/SkyStudio/Fixtures/models-image-2026-11-07.json`) is hand-updated to the
  new contract (stops, description, `max_calls` 1) from the Sky Studio PR's decisions; the other eight records are the
  2026-11-07 export. `models-reference-images-2026-11-24.json` keeps the old stops in its `qwen-angles` record: it is a
  snapshot of Sky Studio #263's catalog and is read only for reference-image limits.
- The contract: [Sky Studio jobs](../architecture/sky-studio-jobs.md) section 12 (stops, meanings, old stops, release order,
  manual regression); [AI interface](../architecture/ai-control-mcp.md) item 39 points there.

## Verification

- `scripts/check-local.sh sky-studio mcp` (every scan guard, then the two suites; native arm64): green. check-sky-studio: all
  9,150 checks and the 32 upload fault checks; check-mcp: all 12,292 checks, the catalog at 97,860 of 100,000 UTF-16 units.
- `ImageOperationChecks` (check-sky-studio): for each axis the parser offers exactly the catalog record's stops; every tilt and
  zoom stop has its words; tilt 45, −45 and zoom 2 are refused and the refusal says what the stops mean; the summary names
  each distance; the existing loop validates all 107 nonzero moves against the record. `ImageApprovalChecks` uses new stops
  for its changed-identity variants.
- `ProviderChecks` (check-mcp): the schema's tilt and zoom enums are exactly the new stops, its note says zoom is the shot
  distance, the guide says what each stop means (the headshot hint included) and no longer says "two steps".
  `GuideContentChecks` validates the new example against the schema and finds the new stops in `fields`.
- Reverse verification: the four source files put back as they are on main, keeping only the two word tables so the checks
  compile and fail on their assertions rather than on a missing name; fixture and checks as changed. check-sky-studio: 91 of
  9,150 failed (parser and catalog differ for tilt and zoom: 2; the word tables: 2; the three old stops accepted: 3; the summary
  without the distance: 3; 81 of the 107 nonzero moves refused by the new record). check-mcp: 14 of 12,289 failed (both enums,
  the note, the ten guide phrases, "two steps"). With the fix restored byte for byte, both suites are green again.
- Review round 1 (Codex): the reconciliation compares whole JSON arrays, so an extra string or decimal in the schema or the
  catalog no longer passes; each of the 107 published moves must go out unchanged in the `/quote` body; a copy of the record
  without tilt 60 must refuse 60 before any quote and still take 30 (until then every check used a catalog identical to the
  parser's list, so removing the catalog gate left them green). `ProviderChecks` finds "Sky Studio makes one provider call
  per move, including ±135°" in the kinds section, and neither "two steps" nor "two calls" anywhere in the guide. With these:
  all 9,259 Sky Studio checks and all 12,294 MCP checks pass. Reverse, one run with four breaks (the catalog gate removed,
  tilt 60 sent as 30, a string "90" added to the fixture's tilt list, the guide saying "135 degrees costs two calls"): 29 of
  9,259 Sky Studio checks failed (the narrowed record 1, the sent move 27, the tilt list 1) and 2 of 12,294 MCP checks (the
  kinds sentence, "two calls"); each break failed only its own checks. Restored byte for byte.
- Not verified here: a real camera move on the new endpoint (paid; Sky Studio's PR carries the provider tests, and the release's
  manual regression is in [Sky Studio jobs](../architecture/sky-studio-jobs.md) section 12) and a real MCP client.

## Lessons

- A value a provider defines is checked against the catalog snapshot both ways (the parser offers exactly the catalog's
  stops), not only schema against parser: when the snapshot is refreshed from a new export, every place SkyCut has to follow
  turns red.
- A meaning can change while the values stay (zoom −1 / 0 / 1 went from steps to distances). Only the words carry that, so the
  schema's note, the guide, the refusal and the approval summary say it, and a check pins the words.
- A gate is tested only by a case it must refuse, and a request only by what goes out: with the catalog identical to the
  parser's list, removing the catalog check left every test green, and validating a move never showed what was sent.
- SkyCut validates against `/models`, so an app with new stops ships only after the server change is live; merging is not a
  release ([Sky Studio jobs](../architecture/sky-studio-jobs.md) section 12).
