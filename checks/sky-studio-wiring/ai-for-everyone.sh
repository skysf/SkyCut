#!/usr/bin/env bash
# A section of checks/sky-studio-wiring.sh: AI editing works on every plan (2026-12-11; docs/plans/2026-10-27-paid-plans-and-
# sky-studio-key.md items 39–44, docs/architecture/sky-studio-account.md "AI editing on every plan").
#
# **Not run alone**: sky-studio-wiring.sh sources it before its final gate and shares fail.
# Behaviour is checked with real App objects in scripts/check-export-profile.sh (checks/ExportProfile/PlanChecks.swift: every tool
# gets past the router under every licence; the first export_video after launch decides its watermark from a settled licence)
# and with pure values in scripts/check-sky-studio.sh (GateChecks). This pins what those cannot see:
#   1. no licence gate: the router names nothing about the plan, the key or the licence; the gate's symbols and the licence's
#      `mcp` flag are gone from every source; the MCP helper reads no plan;
#   2. the class of AI paths whose answer depends on the licence or the key, each settling it itself before its first read
#      (SkyStudioAccount.settledForAI; the router used to wait before every call): exactly these files, in that order, so a
#      keychain prompt or a slow /me never holds up a tool that needs neither (skycut_guide above all;
#      docs/bugfixes/2026-11-10-guide-waits-for-license.md);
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
for name in ["SkyStudioAccount", "SkyCutGates", "SkyCutLicense", "settledLicense", "settledForAI", "aiRefusal", "exportsWithWatermark"]:
    if name in router:
        problems.append(f"Sources/SrtFlow/AIToolRouter.swift names {name}: the router asks nothing about the plan or the key; a tool "
                        "whose answer depends on the licence settles it itself (SkyStudioAccount.settledForAI)")
for path in sources:
    text = code(path)
    for name in ["aiRefusal", "aiAllows", "alwaysAnswered", "answeredBeforeLicenseCheck"]:
        if re.search(r"\b" + name + r"\b", text):
            problems.append(f"{path} uses {name}, the AI gate's: no AI tool is refused for the plan (2026-12-11)")
    if re.search(r"features\.mcp\b", text):
        problems.append(f"{path} reads /me's features.mcp: nothing in this SkyCut depends on it")
if re.search(r"\bvar mcp\b", code("Sources/SrtFlow/SkyStudio/SkyCutLicense.swift")):
    problems.append("SkyCutLicense has an mcp flag again: the licence never decides whether AI editing works")
for path in sorted(Path("Sources/SrtFlowMCP").rglob("*.swift")):
    text = code(path)
    for name in ["skycut_plan", "skystudio.me", "SkyCutLicense", "export_watermark"]:
        if name in text:
            problems.append(f"{path} reads {name}: the MCP helper never looks at the plan (no gate in the helper either)")

# 2. The class that settles the licence itself, each before its first read of it.
expected = {
    "Sources/SrtFlow/AIProjectTools.swift": [("static func status(", ["SkyStudioGenerateTool.statusJSON()", "SkyCutGates.statusJSON("])],
    # set_settings settles before it reads or writes anything (where the router did), never between a change and its snapshot.
    "Sources/SrtFlow/AISettingsTools.swift": [("static func read(", ["snapshot(section: section)"]),
                                              ("static func update(", ["AISettingsApproval.check(", "AIAccessStore.shared.setMode(",
                                                                       'snapshot(section: "all")'])],
    "Sources/SrtFlow/AIExportTools.swift": [("static func export(", ["AIWorkQueue.shared.submit(.export", 'result["watermark"]'])],
    "Sources/SrtFlow/AIRecipeSkyStudio.swift": [("static func recipes(", ["SkyStudioAccount.shared.license.recipes",
                                                                          "SkyStudioAccount.shared.styleRefusal"])],
    "Sources/SrtFlow/AICraftCardsTool.swift": [("static func read(", ["SkyStudioAccount.shared.cardRefusal"])],
    "Sources/SrtFlow/SkyStudio/SkyStudioGenerateTool.swift": [("static func generate(", ["SkyStudioOfficialGenerateTool.applies(args)",
                                                                                       "SkyStudioAccount.shared.hasKey"])],
    "Sources/SrtFlow/AIUpscaleTool.swift": [("static func upscale(", ["SkyStudioAccount.shared.hasKey"])],
    "Sources/SrtFlow/AIVoiceoverInput.swift": [("static func read(", ["SkyStudioAccount.shared.hasKey"])],
    "Sources/SrtFlow/SkyStudio/SkyStudioCharacterManageTool.swift": [("private static func perform(", ["SkyStudioCharacterJobs.read(resume)",
                                                                                                   "SkyStudioCharacterJobs.account()"])],
}
settle = ".settledForAI()"
callers = {str(path) for path in sources if settle in code(path)} - {"Sources/SrtFlow/SkyStudio/SkyStudioAccount.swift"}
for path in sorted(set(expected) - callers):
    problems.append(f"{path} no longer settles the licence (SkyStudioAccount.settledForAI) although its answer depends on it")
for path in sorted(callers - set(expected)):
    problems.append(f"{path} settles the licence: add it to the class here and in docs/architecture/sky-studio-account.md, or keep "
                    "it from waiting for the keychain and Sky Studio when it does not need them")
for path, functions in expected.items():
    if path not in callers:
        continue
    text = code(path)
    for start, reads in functions:
        part = body(text, start)
        at = part.find(settle)
        for read in reads:
            if at < 0 or read not in part or part.index(read) < at:
                problems.append(f"{path}: the licence is settled ({settle}) before {read} in {start.strip()}")
export = body(code("Sources/SrtFlow/AIExportTools.swift"), "static func export(")
if "if !audioOnly { await SkyStudioAccount.shared.settledForAI() }" not in export:
    problems.append("AIExportTools.export settles the licence for a video (a sound-only export has no watermark and does not wait)")
settling = body(code("Sources/SrtFlow/SkyStudio/SkyStudioAccount.swift"), "func settledLicense(")
if not 0 <= settling.find("guard started else { return license }") < settling.find("await prepareKeychain()"):
    problems.append("SkyStudioAccount.settledLicense: only a started account settles (the launch looks at the keychain first; a check that "
                    "calls a tool directly must never read the keychain or ask Sky Studio through it)")
guide = code("Sources/SrtFlow/AIGuideTools.swift")
if "SkyStudioAccount" in guide or "settled" in guide:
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
