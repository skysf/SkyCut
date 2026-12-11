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

# 2. The account step: before routing, its class, no waits inside a line.
handle = body(router, "private func handleRequest(")
check_at, step_at, route_at = (handle.find(s) for s in ["MCPArgumentCheck.problem(", "await AIAccountStep.prepare(tool,",
                                                        "return await routeValidated(request, tool: tool, begin: begin)"])
if not 0 <= check_at < step_at < route_at:
    problems.append("AIToolRouter.handleRequest: the account step comes after the argument check and before routing (its line, the "
                    "Stop check, the round and the editor all come after it)")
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
receipts = body(code("Sources/SrtFlow/SkyStudio/SkyStudioCharacterJobs.swift"), "static func restore(")
read_at, wait_at, compare_at = (receipts.find(s) for s in ["try await read(id)", "await AIAccountStep.prepareAccount()", "try account()"])
if not 0 <= read_at < wait_at < compare_at:
    problems.append("SkyStudioCharacterJobs.restore: get_job's receipt path waits for the account after the receipt is read and "
                    "before the accounts are compared")
step_users = {str(path) for path in sources if "AIAccountStep.prepare" in code(path)}
if step_users != {"Sources/SrtFlow/AIToolRouter.swift", "Sources/SrtFlow/SkyStudio/SkyStudioCharacterJobs.swift"}:
    problems.append(f"the account step runs in the router (and get_job's receipts) only: {sorted(step_users)}")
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
