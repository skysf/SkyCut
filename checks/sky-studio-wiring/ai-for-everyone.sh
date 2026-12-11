#!/usr/bin/env bash
# A section of checks/sky-studio-wiring.sh: AI editing works on every plan (2026-12-11; docs/plans/2026-10-27-paid-plans-and-
# sky-studio-key.md items 39–44, docs/architecture/sky-studio-account.md "AI editing on every plan").
#
# **Not run alone**: sky-studio-wiring.sh sources it before its final gate and shares fail.
# Behaviour is checked with real App objects in scripts/check-export-profile.sh (checks/ExportProfile/PlanChecks.swift and its
# Plan*Checks: every tool gets past the router under every licence; calls that need the account wait for it before their line, a
# Stop or a replaced project then refuses them; the first exports after launch or after buying Pro carry no watermark) and with
# pure values in scripts/check-sky-studio.sh (GateChecks, MeChecks). This pins what those cannot see:
#   1. no licence gate: the router names nothing about the plan, the key or the licence; the gate's symbols are gone from every
#      source; /me's `mcp` is kept only in the stored answer (SkyStudioMe), read by nothing; the MCP helper reads no plan;
#   2. the account step (AIAccountStep, PR #603 review): the router prepares the account right after the argument check and before
#      routing (no line, Stop check, round or window before it); its class is exactly the tools listed below (the switch has no
#      default: a new tool is placed on purpose); no tool waits for the account inside its line, but get_job's Character
#      receipts, after the receipt is read and before the accounts are compared; only a started account prepares, joining the
#      launch's single keychain look (no `.slow` beside it) and an ask on its way;
#   3. the licence is read only where it decides something (the watermark, Sky Studio's styles and craft cards, the plan's status
#      for the AI and Settings): a new reader of the licence must be added here and in the docs, on purpose;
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
        problems.append(f"Sources/SrtFlow/AIToolRouter.swift names {name}: the router asks nothing about the plan; what a call needs "
                        "from the account is prepared by the account step (AIAccountStep)")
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

# 2. The account step and the arrival: the call notes when it arrived and what it addresses, takes the account step before its
#    line, and is checked again after every wait (PR #603 review rounds 1 and 2).
def order(text, needles, why):
    at = [text.find(n) for n in needles]
    if not all(0 <= a for a in at) or at != sorted(at):
        problems.append(why + " (" + " < ".join(needles) + ")")
handle = body(router, "private func handleRequest(")
order(handle, ["AICallArrival(stopSequence: AISession.shared.stopSequence)", "MCPArgumentCheck.problem(",
               "return await routeValidated(request, tool: tool, begin: begin, arrival: arrival)"],
      "AIToolRouter.handleRequest: the Stop count is noted when the call arrives, before routing")
route = body(router, "func routeValidated(")
unqueued = route[:route.index("if call.tool == .look {")]
order(unqueued, ["call.arrival.capture(", "await accountStep(call)", "return await execute(call, begin)"],
      "AIToolRouter.routeValidated: an unqueued call notes what it addresses, then takes the account step")
queued = route[route.index("let keys = await queueKeys(call)"):]
order(queued, ["let keys = await queueKeys(call)", "call.arrival.capture(", "await accountStep(call)", "await enqueue(keys, call)"],
      "AIToolRouter.routeValidated: a queued call notes what it addresses once the session's earlier opens / closes are done, "
      "then takes the account step, then joins its line")
look = route[route.index("if call.tool == .look {"):route.index("let keys = await queueKeys(call)")]
order(look, ["await self.queueKeys(call, awaitingSwitch: waiting)", "call.arrival.capture(", "self.lines.join("],
      "AIToolRouter.routeValidated: a look notes what it addresses before it joins its line")
step_call = body(router, "private func accountStep(")
order(step_call, ["await AIAccountStep.prepare(call.tool, call.arguments, project: call.arrival.project)", "call.arrival.refusal("],
      "AIToolRouter.accountStep: the arrival is checked again right after the account step")
execute = body(router, "private func execute(")
order(execute, ["call.arrival.refusal(", "switch sessions.target(", "round.refusalAfterStop()"],
      "AIToolRouter.execute: after its line the arrival is checked before the call claims a project (the 10 s rule after)")
run = body(router, "private func run(")
order(run, ["try await AIEditorPresenter.prepareEditor(", "call.arrival.refusal(", ".beginIfNeeded(project: project)",
            "try await dispatch("],
      "AIToolRouter.run: after the editor's wait the arrival is checked before the round and the tool")
if router.count("call.arrival.refusal(") != 3:
    problems.append("AIToolRouter: the arrival is checked after each wait (the account step, the line, the editor): exactly three places")
arrival = code("Sources/SrtFlow/AICallArrival.swift")
for needle, why in [("guard now == target else { return Self.changed(target, now: now) }", "another project in its place refuses the call"),
                    ("return AISession.shared.round(for: project).refusal(sinceArrival: stopSequence)", "a Stop since arrival refuses the call")]:
    if needle not in arrival:
        problems.append(f"AICallArrival: {why} ({needle})")
round_code = code("Sources/SrtFlow/AIRound.swift")
if "lastStopSequence = AISession.shared.noteStop()" not in body(round_code, "func stop()") \
        or "guard lastStopSequence > sequence else { return nil }" not in round_code:
    problems.append("AIRound: a Stop is counted, and a call that arrived before it is refused whatever the quiet time")
step = code("Sources/SrtFlow/AIAccountStep.swift")
need = body(step, "static func need(", "\n    }\n\n")
if "default:" in need:
    problems.append("AIAccountStep.need has a default: list every tool, so a new one is placed in the class on purpose")
blocks = re.split(r"\n        case ", need)[1:]
needs = {}
for block in blocks:
    names, _, rest = block.partition(":")
    empty = re.sub(r"\s+", " ", rest).strip().startswith("return Need()")
    for name in re.findall(r"\.(\w+)", names):
        needs.setdefault(name, empty)
# The class (swept 2026-12-11): every tool whose code reads the licence, the key or /me. Changing it changes the docs too
# (docs/architecture/sky-studio-account.md "The account step").
account_class = {"getStatus", "setSettings", "getSettings", "recipes", "craftCards", "saveRecipe", "exportVideo", "generateMedia",
                 "upscaleClip", "changeVoice", "listVoices", "manageVoices", "listCharacters", "getCharacter", "manageCharacters",
                 "addVoiceover"}
for name in sorted(account_class):
    if needs.get(name) is not False:
        problems.append(f"AIAccountStep.need: .{name} reads the licence, the key or /me and takes the account step")
for name, empty in sorted(needs.items()):
    if name not in account_class and not empty:
        problems.append(f"AIAccountStep.need: .{name} takes the account step; add it to the class here and in the docs, on purpose")
paid = re.search(r"case \.generateMedia, \.upscaleClip, \.changeVoice:\s*return Need\(licence: true, key: true, "
                 r"withoutKey: SkyStudioJobKey\.Problem\.noKey\.message\)", need)
if not paid or "withoutKey: AIVoiceoverInput.libraryNeedsKey(id)" not in need:
    problems.append("AIAccountStep.need: a paid tool that cannot run without a key answers its own missing-key error in the step")
callers = {str(path) for path in sources if ".prepareForAI(" in code(path)}
if callers != {"Sources/SrtFlow/AIAccountStep.swift"}:
    problems.append(f"SkyStudioAccount.prepareForAI is called only by the account step, before a line: {sorted(callers)}")
restore = body(code("Sources/SrtFlow/SkyStudio/SkyStudioCharacterJobs.swift"), "static func restore(")
if "prepareAccount" in restore or "prepareForAI" in restore:
    problems.append("SkyStudioCharacterJobs.restore never waits for the account: manage_characters' restores run in its line")
job = body(code("Sources/SrtFlow/AIExportTools.swift"), "static func job(")
order(job, ["try await SkyStudioCharacterJobs.read(id)", "await AIAccountStep.prepareAccount()", "SkyStudioCharacterJobs.restore(id"],
      "AIExportTools.job: get_job's receipt path waits for the account after the receipt is read and before restore compares")
step_users = {str(path) for path in sources if "AIAccountStep.prepare" in code(path)}
if step_users != {"Sources/SrtFlow/AIToolRouter.swift", "Sources/SrtFlow/AIExportTools.swift"}:
    problems.append(f"the account step runs in the router (and get_job's receipts) only: {sorted(step_users)}")
voice = need[need.index("case .addVoiceover:"):]
if voice.find('if (try? args.bool("download_voices")) == true { return Need() }') < 0 \
        or "guard let project, !VideoEditExportGraph.isAudioOnly(project.stateForExport(selectionOnly: false)) else { return Need() }" not in need:
    problems.append("AIAccountStep.need: a voice download and a sound-only export take no account step (the real branch)")
account = code("Sources/SrtFlow/SkyStudio/SkyStudioAccount.swift")
preparing = body(account, "func prepareForAI(")
if not preparing.lstrip().startswith("func prepareForAI(licence: Bool, exportWatermark: Bool, until deadline: Date) async {\n        guard started else { return }"):
    problems.append("SkyStudioAccount.prepareForAI: only a started account prepares (a check calling a tool directly never reads "
                    "the keychain or asks Sky Studio this way)")
for needle, why in [("self.launching != nil || self.lookingAtKeychain != nil", "waits for the launch's look at the keychain"),
                    ("if let lookingAtKeychain { return await lookingAtKeychain.value }", "one keychain look at a time"),
                    ("launching = Task {", "the launch is one task the step can wait for"),
                    ("asking = Task {", "an ask on its way is visible at once"),
                    ("} else if !(exportWatermark && exportsWithWatermark) {", "a video export waits for an ask on its way while the "
                     "answer in force says watermark")]:
    if needle not in account:
        problems.append(f"SkyStudioAccount: {why} ({needle})")
guide = code("Sources/SrtFlow/AIGuideTools.swift")
if "SkyStudioAccount" in guide or "prepareForAI" in guide or "AIAccountStep" in guide:
    problems.append("AIGuideTools reads the account: skycut_guide never waits for the keychain or Sky Studio")

# 3. Where the licence is read at all.
readers = re.compile(r"\bSkyCutLicense\b|\.exportsWithWatermark\b|\.styleRefusal\b|\.cardRefusal\b|account\.license\b"
                     r"|SkyStudioAccount\.shared\.license\b")
allowed = {
    "Sources/SrtFlow/SkyStudio/SkyCutLicense.swift", "Sources/SrtFlow/SkyStudio/SkyCutGates.swift",
    "Sources/SrtFlow/SkyStudio/SkyStudioAccount.swift", "Sources/SrtFlow/SkyStudio/SkyStudioStyleLibrary.swift",
    "Sources/SrtFlow/SkyStudio/SkyStudioProHints.swift", "Sources/SrtFlow/SkyStudio/SkyStudioSettingsSection.swift",
    "Sources/SrtFlow/AIRecipeSkyStudio.swift", "Sources/SrtFlow/AIRecipeSettingsList.swift", "Sources/SrtFlow/AICraftCardsTool.swift",
    "Sources/SrtFlow/AIExportTools.swift", "Sources/SrtFlow/VideoEditExporter.swift", "Sources/SrtFlow/AIProjectTools.swift",
    "Sources/SrtFlow/AISettingsTools.swift",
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
