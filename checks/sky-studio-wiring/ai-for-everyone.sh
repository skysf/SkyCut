#!/usr/bin/env bash
# A section of checks/sky-studio-wiring.sh: AI editing works on every plan (2026-12-11; docs/plans/2026-10-27-paid-plans-and-
# sky-studio-key.md items 39–44, docs/architecture/sky-studio-account.md "AI editing on every plan").
#
# **Not run alone**: sky-studio-wiring.sh sources it before its final gate and shares fail.
# Behaviour is checked with real App objects in scripts/check-export-profile.sh (checks/ExportProfile/PlanChecks.swift and its
# Plan*Checks: every tool gets past the router under every licence; while the account is being checked, edits, skycut_guide,
# get_status and get_settings answer and every cloud call answers account_checking at once, asking nothing; exports decide by the
# real snapshot at their project's line and the licence when the encode starts) and with pure values in scripts/check-sky-studio.sh
# (GateChecks, MeChecks). This pins what those cannot see:
#   1. no licence gate: the router names nothing about the plan, the key or the licence; the gate's symbols are gone from every
#      source; /me's `mcp` is kept only in the stored answer (SkyStudioMe), read by nothing; the MCP helper reads no plan;
#   2. no AI call waits for the account (PR #603 review round 3, the redesign the user approved): one synchronous check right after
#      the argument check (AIAccountStep.check, from memory: SkyStudioAccount.aiReadiness); export_video's snapshot at its line,
#      before the claim, and its encode-start decision in the same step as the exporter's; no `await` on the account anywhere on the
#      router's path; the waits of review rounds 1–2 (prepareForAI, the arrival, the Stop count) stay deleted; the class is exactly
#      the tools listed below (the switch has no default: a new tool is placed on purpose);
#   3. the licence is read only where it decides something (the watermark, Sky Studio's styles and craft cards, the plan's status
#      for the AI and Settings, the account check's failure): a new reader of the licence must be added here and in the docs;
#   4. no AI-facing or user-facing sentence says AI editing needs a plan, or mentions the SkyCut trial as a way to it.

python3 - <<'PY' || fail "AI editing on every plan (2026-12-11): see the lines above (docs/architecture/sky-studio-account.md)"
import re
import sys
from pathlib import Path

def code(path):
    """Swift without // comments: a name in a comment is not a call."""
    return "\n".join(line.split("//", 1)[0] for line in Path(path).read_text().splitlines())

def body(text, start, end="\n    }\n"):
    begin = text.index(start)
    return text[begin:text.index(end, begin)]

problems = []
sources = sorted(Path("Sources").rglob("*.swift"))

# 1. No licence gate.
router = code("Sources/SrtFlow/AIToolRouter.swift")
for name in ["SkyStudioAccount", "SkyCutGates", "SkyCutLicense", "settledLicense", "settledForAI", "prepareForAI", "aiRefusal",
             "exportsWithWatermark"]:
    if name in router:
        problems.append(f"Sources/SrtFlow/AIToolRouter.swift names {name}: the router asks nothing about the plan; whether a call "
                        "can rely on the account is AIAccountStep's synchronous check")
for path in sources:
    text = code(path)
    for name in ["aiRefusal", "aiAllows", "alwaysAnswered", "answeredBeforeLicenseCheck", "settledForAI", "settledLicense"]:
        if re.search(r"\b" + name + r"\b", text):
            problems.append(f"{path} uses {name}: no AI tool is refused for the plan, and no tool settles the licence itself (2026-12-11)")
    if re.search(r"features\??\.mcp\b", text):
        problems.append(f"{path} reads /me's mcp: nothing in this SkyCut depends on it (only the stored answer keeps it)")
me = code("Sources/SrtFlow/SkyStudio/SkyStudioMe.swift")
if "try container.encode(mcp ?? true, forKey: .mcp)" not in me or "var mcp: Bool?" not in me:
    problems.append("SkyStudioMe.Features: keep `mcp` in the stored answer, as sent or true (an older SkyCut of the same identity needs it)")
if re.search(r"\bvar mcp\b", code("Sources/SrtFlow/SkyStudio/SkyCutLicense.swift")):
    problems.append("SkyCutLicense has an mcp flag again: the licence never decides whether AI editing works")
for path in sorted(Path("Sources/SrtFlowMCP").rglob("*.swift")):
    text = code(path)
    for name in ["skycut_plan", "skystudio.me", "SkyCutLicense", "export_watermark"]:
        if name in text:
            problems.append(f"{path} reads {name}: the MCP helper never looks at the plan (no gate in the helper either)")

# 2. No AI call waits for the account: one synchronous check after the argument check (PR #603 review round 3).
def order(text, needles, why):
    at = [text.find(n) for n in needles]
    if not all(0 <= a for a in at) or at != sorted(at):
        problems.append(why + " (" + " < ".join(needles) + ")")
handle = body(router, "private func handleRequest(")
order(handle, ["MCPArgumentCheck.problem(", "if let unready = AIAccountStep.check(tool, AIToolArguments(request.arguments)) {",
               "return await routeValidated(request, tool: tool, begin: begin)"],
      "AIToolRouter.handleRequest: the account is checked right after the argument check, before any line, claim, round or window")
execute = body(router, "private func execute(")
order(execute, ["guard begin() else {", "explicitID: call.explicitProject, remembered: call.request.project, session: call.session, "
                "client: call.client, claims: false", "switch AIExportTools.snapshot(project) {", "switch sessions.target(",
                "round.refusalAfterStop()"],
      "AIToolRouter.execute: export_video takes its snapshot once its line reached it, without claiming, and answers a video "
      "while the account is being checked before it claims a project (the 10 s Stop rule after, as on main)")
# The only account touchpoints on the router's path, and none of them waits.
touch = re.compile(r"SkyStudioAccount|AIAccountStep|aiReadiness|settled|prepareAccount|prepareForAI|AICallArrival")
touched = [line.strip() for line in router.splitlines() if touch.search(line)]
if touched != ["if let unready = AIAccountStep.check(tool, AIToolArguments(request.arguments)) {"]:
    problems.append(f"AIToolRouter: the account is touched in one place only (AIAccountStep.check), never awaited: {touched}")
for line in router.splitlines():
    if "await" in line and re.search(r"account|Account|snapshot|settle|prepare\(|arrival", line):
        problems.append(f"AIToolRouter awaits something about the account: {line.strip()}")
step = code("Sources/SrtFlow/AIAccountStep.swift")
if re.search(r"\bawait\b|\basync\b", step):
    problems.append("AIAccountStep waits: the check is synchronous, from memory (no AI call waits for the account)")
account = code("Sources/SrtFlow/SkyStudio/SkyStudioAccount.swift")
readiness = body(account, "private func aiReadiness(_ license: SkyCutLicense) -> Readiness {")
moment = body(account, "func licenceMoment() -> LicenceMoment {")
if "await" in readiness or "await" in moment or "await" in body(account, "func planJSONForAI() -> JSONValue {"):
    problems.append("SkyStudioAccount.aiReadiness / planJSONForAI wait: they answer from memory, at once")
order(readiness, ["guard started else { return .ready }",
                  "if launching != nil || checking || asking != nil || authorizingKeychain { return .checking }",
                  "guard hasKey, license.basis != .server else { return .ready }", "case .needsKeychainPermission?:",
                  "refreshIfDue(.beforeUse)", "if asking != nil { return .checking }"],
      "SkyStudioAccount.aiReadiness: only a started account is checked; anything in flight = checking; no key or an answer in "
      "force (offline too) = ready; a keychain the user must open = failed, never asked again; an answer that ran out is asked "
      "in the background (the backoff kept), never waited for")
# One licence result (PR #603 review round 4): the licence evaluated once at one moment, the readiness and the watermark from it.
order(moment, ["let at = Date()", "let license = SkyCutLicense.evaluate(stored, hasKey: hasKey, now: at)",
               "let readiness = aiReadiness(license)", "watermark: SkyCutGates.watermark(license: license, enforced: SkyCutGates.enforced())"],
      "SkyStudioAccount.licenceMoment: one evaluation at one moment gives the readiness and the watermark")
if moment.count("Date()") != 1 or "func aiReadiness() -> Readiness { aiReadiness(license) }" not in account:
    problems.append("SkyStudioAccount: the licence moment reads the clock once, and aiReadiness() is the same rule on the licence now")
# An answer already run out when it arrives is a failure with the backoff (PR #603 review round 4), never stored as if valid.
asking_body = body(account, "private func ask(with key: String) async {")
order(asking_body, ["let answer = SkyStudioStoredAnswer(me: me, receivedAt: Date())",
                    "guard SkyCutLicense.evaluate(answer, hasKey: true, now: answer.receivedAt).basis == .server else {",
                    "lastFailure = Date()", "problem = .unreachable(", "return\n", "replaceStored(answer)"],
      "SkyStudioAccount.ask: an answer already run out when it arrives counts as a failure (backoff, a reason), not as an answer")
for path in sources:
    text = code(path)
    for name in ["prepareForAI", "waitWhile", "prepareAccount", "sinceArrival", "stopSequence", "noteStop", "AICallArrival",
                 "lookingAtKeychain"]:
        if re.search(r"\b" + name + r"\b", text):
            problems.append(f"{path} uses {name}: the account waits of review rounds 1–2 were deleted, not guarded (round 3)")
if Path("Sources/SrtFlow/AICallArrival.swift").exists():
    problems.append("Sources/SrtFlow/AICallArrival.swift is back: the router follows main's route / queue / execute / Stop logic")
if "static let stopQuietSeconds = 10.0" not in code("Sources/SrtFlow/AISession.swift"):
    problems.append("AISession.stopQuietSeconds is main's constant (the 10 s Stop rule unchanged)")
need = body(step, "static func need(", "\n    }\n\n")
if "default:" in need:
    problems.append("AIAccountStep.need has a default: list every tool, so a new one is placed in the class on purpose")
needs = {}
for block in re.split(r"\n        case ", need)[1:]:
    names, _, rest = block.partition(":")
    answer = re.sub(r"\s+", " ", rest).strip()
    for name in re.findall(r"\.(\w+)", names):
        needs.setdefault(name, answer)
# The class (swept 2026-12-11, round 3): the calls that read the key, /me or Sky Studio before anything else. Changing it changes
# the docs too (docs/architecture/sky-studio-account.md "The account check").
plain = {"craftCards", "listVoices", "manageVoices", "listCharacters", "getCharacter", "manageCharacters", "saveRecipe"}
for name in sorted(plain):
    if not needs.get(name, "").startswith("return Need()"):
        problems.append(f"AIAccountStep.need: .{name} reads the key or Sky Studio and is checked")
for name in ["generateMedia", "upscaleClip", "changeVoice"]:
    if not needs.get(name, "").startswith("return Need(withoutKey: SkyStudioJobKey.Problem.noKey.message)"):
        problems.append(f"AIAccountStep.need: .{name} is paid and answers its own missing-key error at the check")
if not needs.get("setSettings", "").startswith('guard let mode = (try? args.string("ai_access_mode")).flatMap(AIAccessMode.init(rawValue:)), '
                                               'mode != AIAccessStore.shared.mode else { return nil } return Need()'):
    problems.append("AIAccountStep.need: set_settings is checked only when the permission mode really changes (the voice consent)")
voice = needs.get("addVoiceover", "")
order(voice, ['if (try? args.bool("download_voices")) == true { return nil }', 'if args.has("resume") { return Need() }',
              "case nil: return nil", "case .library(let id)?: return Need(withoutKey: AIVoiceoverInput.libraryNeedsKey(id))"],
      "AIAccountStep.need: add_voiceover by branch (a voice download and a Kokoro voice by name take no check)")
later = {"getStatus", "getSettings", "exportVideo", "recipes", "getJob"}
for name, answer in sorted(needs.items()):
    if name in plain | later | {"generateMedia", "upscaleClip", "changeVoice", "setSettings", "addVoiceover"}:
        continue
    if not answer.startswith("return nil"):
        problems.append(f"AIAccountStep.need: .{name} is checked; add it to the class here and in the docs, on purpose")
for name in sorted(later):
    if not needs.get(name, "").startswith("return nil"):
        problems.append(f"AIAccountStep.need: .{name} decides later by its real branch, never at the router's check")
tools = code("Sources/SrtFlow/AIExportTools.swift")
snapshot = body(tools, "static func snapshot(")
order(snapshot, ["let state = project.stateForExport(selectionOnly: false)", "!VideoEditExportGraph.isAudioOnly(state)",
                 'AIAccountStep.unready(nothingDone: "Nothing was exported")'],
      "AIExportTools.snapshot: a sound-only export goes on whatever the account; only a video asks whether it is ready")
export = body(tools, "static func export(")
start = export[export.index("let position = AIWorkQueue.shared.submit(.export, jobID: job.id) {"):]
order(start, ["work.started = true", "let licence = SkyStudioAccount.shared.licenceMoment()",
              'if !audioOnly, let unready = AIAccountStep.unready(licence, nothingDone: "Nothing was exported") {',
              "AIExportDestination.release(chosen)", "AIJobs.shared.finish(job, .failed, message: unready.message", "return\n",
              "exporter.export(for: project, state: state", "licensedWatermark: licence.watermark)",
              "if exporter.isExporting { watermark.decide(exporter.watermarked, licence: licence) }"],
      "AIExportTools.export: the encode start takes one licence result and uses it for the whole job (an account being checked: "
      "the name released, the job failed with the retry details, no file; else the exporter's watermark and the note from it)")
if start.count("licenceMoment()") != 1 or "exportsWithWatermark" in tools:
    problems.append("AIExportTools: one licence result per export job, never the licence read again (PR #603 review round 4)")
if "var state = snapshot ?? project.stateForExport(selectionOnly: false)" not in export \
        or "case .exportVideo: return try await AIExportTools.export(args, project, state: exportState)" not in router:
    problems.append("export_video exports the snapshot its line took (AIToolRouter passes it; no guess at enqueue)")
job = body(tools, "static func job(")
order(job, ["try await SkyStudioCharacterJobs.read(id)", 'AIAccountStep.unready(nothingDone: "Nothing was restored")',
            "SkyStudioCharacterJobs.restore(id"],
      "AIExportTools.job: get_job checks the account only after it found a Character receipt, before restore compares accounts")
restore = body(code("Sources/SrtFlow/SkyStudio/SkyStudioCharacterJobs.swift"), "static func restore(")
if re.search(r"AIAccountStep|aiReadiness|await SkyStudioAccount", restore):
    problems.append("SkyStudioCharacterJobs.restore never waits for or checks the account itself (its callers did, from memory)")
recipes = body(code("Sources/SrtFlow/AIRecipeSkyStudio.swift"), "static func recipes(")
order(recipes, ["let checking = SkyStudioAccount.shared.aiReadiness() == .checking",
                "let listing = checking ? library.listing : await library.refreshedListing()",
                'if let unready = AIAccountStep.unready(nothingDone: "Nothing was read") { throw unready }', "library.read(style.id"],
      "AIRecipeSkyStudio.recipes: the list answers from this Mac while the account is being checked; reading a Sky Studio style "
      "answers account_checking then")
status = code("Sources/SrtFlow/AIProjectTools.swift")
settings = code("Sources/SrtFlow/AISettingsTools.swift")
if 'result["skycut_plan"] = SkyStudioAccount.shared.planJSONForAI()' not in status or '"plan": account.planJSONForAI(),' not in settings \
        or '"api_key_configured": account.aiReadiness() == .checking ? .null : .bool(account.hasKey),' not in settings \
        or "SkyStudioAccount.shared.aiReadiness() == .checking\n                ? SkyCutGates.checkingJSON() : await SkyStudioModelStatus.read(" not in status:
    problems.append("get_status / get_settings answer from memory: one account JSON (checking: true while it is checked), the "
                    "key unknown and the models flagged then")
guide = code("Sources/SrtFlow/AIGuideTools.swift")
if "SkyStudioAccount" in guide or "AIAccountStep" in guide:
    problems.append("AIGuideTools reads the account: skycut_guide never depends on the keychain or Sky Studio")

# 3. Where the licence is read at all.
readers = re.compile(r"\bSkyCutLicense\b|\.exportsWithWatermark\b|\.styleRefusal\b|\.cardRefusal\b|account\.license\b"
                     r"|SkyStudioAccount\.shared\.license\b")
allowed = {
    "Sources/SrtFlow/SkyStudio/SkyCutLicense.swift", "Sources/SrtFlow/SkyStudio/SkyCutGates.swift",
    "Sources/SrtFlow/SkyStudio/SkyStudioAccount.swift", "Sources/SrtFlow/SkyStudio/SkyStudioStyleLibrary.swift",
    "Sources/SrtFlow/SkyStudio/SkyStudioProHints.swift", "Sources/SrtFlow/SkyStudio/SkyStudioSettingsSection.swift",
    "Sources/SrtFlow/AIRecipeSkyStudio.swift", "Sources/SrtFlow/AIRecipeSettingsList.swift", "Sources/SrtFlow/AICraftCardsTool.swift",
    "Sources/SrtFlow/AIExportTools.swift", "Sources/SrtFlow/VideoEditExporter.swift", "Sources/SrtFlow/AIProjectTools.swift",
    "Sources/SrtFlow/AISettingsTools.swift", "Sources/SrtFlow/AIAccountStep.swift",
}
for path in sources:
    if str(path) not in allowed and readers.search(code(path)):
        problems.append(f"{path} reads SkyCut's licence: it decides only the watermark, Sky Studio's styles and craft cards and the "
                        "plan's status; a new reader goes into this list and the docs on purpose (never a gate on an AI tool)")

# 4. Words: nothing says AI editing needs a plan; the SkyCut trial is no way to anything.
phrases = ["SkyCut trial", "or the trial", "or a trial", "Pro or trial", "AI tools need", "use AI editing", "plan that includes MCP",
           "plan does not allow AI", "whether AI apps can edit", "AI editing turns off", "include AI editing"]
worded = [*sorted(Path("Sources/SrtFlowMCPKit").glob("*.swift")), *sources, *sorted(Path("Sources/SrtFlow/Resources").glob("*.lproj/Localizable.strings"))]
for path in dict.fromkeys(worded):
    text = code(path) if path.suffix == ".swift" else Path(path).read_text()
    for phrase in phrases:
        if phrase in text:
            problems.append(f"{path} says \"{phrase}\": AI editing works on every plan; SkyCut Pro is the watermark and Sky Studio's "
                            "styles and craft cards (2026-12-11)")

for problem in problems:
    print("✗ " + problem, file=sys.stderr)
sys.exit(1 if problems else 0)
PY
