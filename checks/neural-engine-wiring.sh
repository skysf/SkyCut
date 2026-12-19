#!/usr/bin/env bash
# Scan guard: SkyCut's Neural Engine work runs only through NeuralWork, and the status is read, never probed
# (docs/plans/2026-12-18-neural-engine-status.md section 9; docs/bugfixes/2026-12-18-vision-hangs-behind-neural-engine-compiles.md).
# - Vision's requests (VNImageRequestHandler), the sound classifier (SoundLabelScores.classify) and Kokoro's load
#   (KokoroEngine.load) appear only in their adapters, and each adapter calls them only inside NeuralWork.shared.run of its
#   kind: never on MediaReadQueue (a hung call there stopped every other job on the queue), never in a task group (which waits
#   for every child).
# - The compile service's path is written once (NeuralEngineService).
# - get_status and get_settings read the one report (NeuralEngineStatusJSON.current()); nothing samples at launch: the App's
#   launch code never touches the monitor.
# - No string table names the service, osascript or an API (the person sees Apple's name, plan 8.3).
# - An attempt's instance lives only in the ledger: NeuralWork keeps its id and asks which are stale.
# - Every look counts the frames it couldn't read, and a composed picture is waited for within a bound; "no text stays on screen"
#   only with every frame described.
# - The first app-wide pin on administrator rights: only NeuralEngineRestart asks for them; a restart starts only with a click
#   value only NeuralEngineRestartButton can make; its children start, and are ended, only in NeuralEngineChild, never after their
#   end was asked for; the restart's child has its own deadline; quitting ends it itself; the real runner is private to the App's
#   one restart, so no check can run it (checks inject a recorder).
# - No sentence promises a restart, in the three languages, the AI's answers or its guide: the click asks macOS for an
#   administrator's permission to stop the service, and macOS starts it again when it needs it. Read for a word of restarting: every
#   literal in the Neural Engine's folder, and any other that names the Neural Engine. Such a word stands only in the button's name
#   (Restart…), the field's and get_status's names, and the two outcomes listed below.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 - <<'PYTHON'
import pathlib, re, sys

def code(path):
    return "\n".join(line.split("//", 1)[0] for line in pathlib.Path(path).read_text().splitlines())

sources = {str(p): code(p) for p in pathlib.Path("Sources").rglob("*.swift")}
failures = []
def require(condition, message):
    if not condition:
        failures.append(message)

def only_in(needle, allowed, what):
    found = sorted(path for path, text in sources.items() if needle in text)
    require(set(found) <= set(allowed), f"{what} only in {', '.join(allowed)}; found in {', '.join(found)}")

# Who may call the framework at all.
only_in("VNImageRequestHandler(", ["Sources/SrtFlow/AIVision.swift"], "Vision's requests (VNImageRequestHandler)")
only_in("SoundLabelScores.classify(", ["Sources/SrtFlow/AIListenSourceSound.swift"], "the sound classifier (SoundLabelScores.classify)")
only_in("KokoroEngine.load(", ["Sources/SrtFlow/KokoroVoiceSpeech.swift"], "Kokoro's load (KokoroEngine.load)")
only_in("ANECompilerService.xpc", ["Sources/SrtFlow/NeuralEngine/NeuralEngineService.swift"], "the compile service's path")

# Each adapter runs it only inside NeuralWork of its kind.
vision = sources["Sources/SrtFlow/AIVision.swift"]
analyze = vision.split("static func analyze(", 1)[1].split("\n    }\n", 1)[0]
require("NeuralWork.shared.run(.vision" in analyze and "MediaReadQueue" not in vision,
        "AIVision.analyze runs Vision only through NeuralWork.shared.run(.vision, …), never on MediaReadQueue")
require("try? handler.perform" not in vision and "try handler.perform" in vision,
        "Vision's errors come back to NeuralWork (no try? around handler.perform)")
sound = sources["Sources/SrtFlow/AIListenSourceSound.swift"]
describe = sound.split("private static func describe(", 1)[1]
require("NeuralWork.shared.run(.classifier" in describe and "try classify(samples, rate)" in describe.split("NeuralWork.shared.run(.classifier", 1)[1].split("})", 1)[0],
        "listen describe runs the classifier's whole call inside NeuralWork.shared.run(.classifier, …)")
require("stop.task = Task" in sound, "a describe job's cancel cancels its task (stop.task)")
words = sources["Sources/SrtFlow/AIListenSourceWords.swift"]
require("BoundedReply.within(NeuralBudget.words)" in words, "listen's words step is one bounded reply (BoundedReply.within(NeuralBudget.words))")
require("on: MediaReadQueue.words" in words and "MediaReadQueue.analysis" not in words,
        "listen's words read their sound on their own lines (MediaReadQueue.words), never on analysis")
require("service.cancelCurrent()" in words, "an abandoned words step tells the speech recogniser to stop")
bounded = sources["Sources/SrtFlow/NeuralEngine/BoundedReply.swift"]
require("{ giveUp() }" in bounded.split("timers.asyncAfter", 1)[1].split("\n", 1)[0] and "task.cancel()" in bounded,
        "BoundedReply cancels the step it stops waiting for")
work = sources["Sources/SrtFlow/NeuralEngine/NeuralWork.swift"]
require("ledger.slotHolders" in work and not re.search(r"var instance\b", work),
        "NeuralWork asks the ledger which attempts hold only their slots and keeps no instance of its own")
voice = sources["Sources/SrtFlow/KokoroVoiceSpeech.swift"]
speak = voice.split("func speak(", 1)[1].split("\n    }\n", 1)[0]
require("NeuralWork.shared.run(.voice" in speak and "MediaReadQueue" not in voice,
        "Kokoro reads a line only through NeuralWork.shared.run(.voice, …), never on MediaReadQueue")
require(speak.find("case .success(let line)") < speak.find("try Task.checkCancellation()") < speak.find("AIAudioFileWriter.writeVoiceover("),
        "Kokoro writes a line only after NeuralWork's success and a last look at the caller's cancel")
require("computeUnits: .cpuAndGPU" in voice, "Kokoro loads with .cpuAndGPU (N1's pick)")
require("NeuralWork.shared.voice.async { box.unload() }" in voice, "Kokoro unloads on NeuralWork's serial voice queue")

# No task group around Neural Engine work.
for path in ["Sources/SrtFlow/NeuralEngine/NeuralWork.swift", "Sources/SrtFlow/NeuralEngine/BoundedReply.swift",
             "Sources/SrtFlow/AIVision.swift", "Sources/SrtFlow/AIListenSourceSound.swift",
             "Sources/SrtFlow/AIListenSourceWords.swift", "Sources/SrtFlow/KokoroVoiceSpeech.swift",
             "Sources/SrtFlow/AIPictureProbe.swift", "Sources/SrtFlow/AILookText.swift", "Sources/SrtFlow/AILookShots.swift"]:
    require("TaskGroup" not in sources[path], f"{path}: no task group around Neural Engine work (it waits for every child)")

# Every look's Vision work shares a budget and says what it covered.
for path in ["Sources/SrtFlow/AILookTool.swift", "Sources/SrtFlow/AILookFiles.swift", "Sources/SrtFlow/AILookShots.swift",
             "Sources/SrtFlow/AILookText.swift"]:
    require("NeuralBudget(seconds: NeuralBudget.look)" in sources[path] and "\"vision_coverage\"" in sources[path],
            f"{path}: one look budget and vision_coverage in the answer")
require("NeuralBudget(seconds: NeuralBudget.subjectFocus)" in sources["Sources/SrtFlow/AIPictureProbe.swift"],
        "subject focus has its own 15 s budget")

# Frames that couldn't be read are counted, never dropped; a composed picture has a bound.
for path in ["Sources/SrtFlow/AILookTool.swift", "Sources/SrtFlow/AILookFiles.swift", "Sources/SrtFlow/AILookShots.swift",
             "Sources/SrtFlow/AILookText.swift", "Sources/SrtFlow/AIPictureProbe.swift"]:
    require("coverage.count(missed: " in sources[path], f"{path}: frames it couldn't read count in its coverage")
composer = sources["Sources/SrtFlow/AIFrameComposer.swift"]
require("AIFrameComposer.request(generator, " in composer.split("BoundedReply.within(AIFrameComposer.momentWait)", 1)[-1].split("\n        }\n", 1)[0]
        and composer.count("AIFrameComposer.request(") == 1 and composer.count("generator.image(") == 1,
        "AIFrameComposer asks for a composed picture once, only within momentWait (over unreadable media it may never come)")
scan = sources["Sources/SrtFlow/AILookText.swift"]
require("let partly = coverage.complete ? nil" in scan and 'payload["found"] = .string(partly' in scan
        and 'payload["subtitle_overlaps"] = .string(partly' in scan,
        "text_scan says that nothing is there only with every frame described (coverage.complete)")
inspection = sources["Sources/SrtFlow/AIInspectionPicture.swift"]
require("outcome.sampled += batch.frames.map" in inspection and "outcome.sampled.count < sampling.times.count" in inspection,
        "inspect_video lists the sampled pictures it read and names the unread ones as a limitation")
require("leftOut += AIClipsWithoutPicture.onScreen(state, at: times," in inspection
        and "AIClipsWithoutPicture.onScreen(state, at: times," in sources["Sources/SrtFlow/AILookTool.swift"],
        "a timeline look and inspect_video name the clips the composition left out at every sampled moment, black or not")

# One report for get_status and get_settings; nothing at launch.
for path in ["Sources/SrtFlow/AIProjectTools.swift", "Sources/SrtFlow/AISettingsTools.swift"]:
    require('"neural_engine": NeuralEngineStatusJSON.current()' in sources[path], f"{path}: neural_engine from NeuralEngineStatusJSON.current()")
for path, text in sources.items():
    for match in re.finditer(r'"neural_engine"\s*:\s*([A-Za-z.]+\(\))?', text):
        require(match.group(1) == "NeuralEngineStatusJSON.current()", f"{path}: every neural_engine answer is the one report ({match.group(0)})")
launch = [path for path, text in sources.items() if "applicationDidFinishLaunching" in text or re.search(r"^@main\b", text, re.M)]
require(bool(launch), "the App's launch code was found (applicationDidFinishLaunching / @main)")
for path in launch:
    require("NeuralEngine" not in sources[path] and "NeuralWork" not in sources[path], f"{path}: nothing Neural Engine at launch")

# Administrator rights only in NeuralEngineRestart; the restart only from the two buttons; no check runs the real runner.
only_in("administrator privileges", ["Sources/SrtFlow/NeuralEngine/NeuralEngineRestart.swift"], "administrator rights")
for api in ["AuthorizationExecuteWithPrivileges", "AuthorizationCreate", "SMJobBless", "SMAppService", "STPrivilegedTask"]:
    only_in(api, [], api)
only_in("NeuralEngineClick()", ["Sources/SrtFlow/NeuralEngine/NeuralEngineRestartButton.swift"], "a restart click")
only_in(".start(NeuralEngineClick", ["Sources/SrtFlow/NeuralEngine/NeuralEngineRestartButton.swift"], "starting a restart")
only_in("clickForChecks", ["Sources/SrtFlow/NeuralEngine/NeuralEngineRestartButton.swift"], "the checks' click")
only_in("NeuralEngineRestart.shared.cancel()", ["Sources/SrtFlow/NeuralEngine/NeuralEngineRestartButton.swift"], "cancelling a restart")
restart = sources["Sources/SrtFlow/NeuralEngine/NeuralEngineRestart.swift"]
button = sources["Sources/SrtFlow/NeuralEngine/NeuralEngineRestartButton.swift"]
require("fileprivate init()" in button and "struct NeuralEngineClick" in button,
        "only NeuralEngineRestartButton can make a click (its initializer is fileprivate)")
debug = button.split("#if DEBUG", 1)[-1]
require("clickForChecks" not in button.split("#if DEBUG", 1)[0] and "precondition(restart !== NeuralEngineRestart.shared" in debug,
        "the checks' click exists only in debug builds and never works on the App's restart")
require(len(re.findall(r"^    func \w+\(", restart, re.M)) == 2 and "func start(_ click: NeuralEngineClick)" in restart and "func cancel()" in restart,
        "the restart has two entries: start, only with a click, and cancel")
require("nonisolated private static func realRunner(" in restart and restart.count("realRunner(") == 2
        and "runner: { realRunner($0, $1, $2, $3) }" in restart and "runner: @escaping Runner," in restart,
        "the real runner is private and only the shared restart has it (no default runner)")
require("NeuralEngineChild.run(executable, arguments, deadline: seconds, handle: handle)" in restart and "Task.sleep" not in restart,
        "the restart's child has its own deadline, where it runs (no timer on the main actor)")
require("NSApplication.willTerminateNotification" in restart and "if !handle.endForQuitting()" in restart,
        "quitting ends the restart's child itself, waits (bounded) until it is known to have ended, and says when it isn't")
require("stillThere(known) == false else { return (.notVerified" in restart
        and "guard let runs = stillThere(last) else { throw" in sources["Sources/SrtFlow/NeuralEngine/NeuralEngineService.swift"],
        "the instance SkyCut knows is gone only once the kernel says so of it (a scan can miss one)")
require("|| exit 65" in restart and "|| exit 66" in restart and "with administrator privileges" in restart
        and "same || exit 65; \\\n        /bin/kill -9 " in restart and restart.count("/bin/kill -9") == 1,
        "the root script checks the target before its kill (65, 66), the start line last, and kills only by pid")
killers = sorted(path for path, text in sources.items() if "/NeuralEngine/" in path and "SIGKILL" in text)
require(killers == ["Sources/SrtFlow/NeuralEngine/NeuralEngineChild.swift"], f"only NeuralEngineChild kills a process of its own ({killers})")
child = sources["Sources/SrtFlow/NeuralEngine/NeuralEngineChild.swift"]
require("kill(process.processIdentifier, SIGKILL)" in child and child.count("kill(") == 1 and "readDataToEndOfFile" not in child,
        "a child is killed by its own process only, and its output is read with a bound")
start = child.split("func start(_ process: Process)", 1)[-1].split("\n    }\n", 1)[0]
require(child.count("process.run()") == 1 and -1 < start.find("starting.lock()") < start.find("guard !ended else { return false }") < start.find("process.run()"),
        "a child starts in one place, never once its end was asked for")
require("ran.finished && ran.status == 0 && ran.whole" in sources["Sources/SrtFlow/NeuralEngine/NeuralEngineService.swift"],
        "a child's output is an answer only as a whole")
# Stopping by name is refused here too (the words are split because checks/test-app-cleanup.sh reads any script naming them
# as using them).
for by_name in ["pk" + "ill", "kill" + "all", "launch" + "ctl"]:
    require(by_name not in restart, f"the restart stops by pid, never with {by_name}")
check_sources = {str(p): p.read_text() for p in pathlib.Path("checks").rglob("*.swift")}
for path, text in check_sources.items():
    for needle in ["NeuralEngineRestart.shared.start", "clickForChecks(.shared", "clickForChecks(NeuralEngineRestart.shared", "realRunner",
                   "NeuralEngineChild.run(NeuralEngineRestart", 'NeuralEngineChild.run("/usr/bin/osascript']:
        require(needle not in text, f"{path}: no check runs the real restart ({needle})")
    for match in re.finditer(r"NeuralEngineRestart\(monitor:[^)]*\)", text):
        require("runner:" in match.group(0), f"{path}: a check's restart always has a recorder (runner:)")

# The words never name the service, osascript or an API.
for table in pathlib.Path("Sources/SrtFlow/Resources").glob("*.lproj/Localizable.strings"):
    text = table.read_text()
    for word in ["ANECompilerService", "osascript", "aned"]:
        require(re.search(r'=\s*"[^"]*\b' + word + r'\b', text) is None, f"{table}: no string names {word}")

# Nothing promises a restart.
RESTARTS = {"en": r"restart", "es": r"reinici", "zh-Hans": r"重新启动|重启"}
BUTTON = {"en": "Restart…", "es": "Reiniciar…", "zh-Hans": "重新启动…"}
OUTCOMES = {"Restart cancelled", "Nothing was stopped: it had already ended or restarted"}
def promises(text, language="en"):
    text = re.sub(r"restart_neural_engine|restart_requested|restart\.state|\brestart (?=\(what came of the user's click)", "", text.replace(BUTTON[language], ""))
    return re.search(RESTARTS[language], text, re.I) is not None
entry = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";', re.M)
tables = {language: dict(entry.findall(pathlib.Path(f"Sources/SrtFlow/Resources/{language}.lproj/Localizable.strings").read_text()))
          for language in RESTARTS}
require(promises("Restarting it may help.") and promises("重新启动它", "zh-Hans") and promises("lo reinicia", "es") and not promises("Click Restart…"),
        "the rule itself tells a promise from the button's name")
interpolation = re.compile(r"\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)")
literal = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
seen = 0
for path, text in sources.items():
    blocks = re.findall(r'"""(.*?)"""', text, re.S)
    for said in blocks + literal.findall(interpolation.sub("", re.sub(r'""".*?"""', "", text, flags=re.S))):
        about = "/NeuralEngine/" in path or re.search(r"neural[ _]engine", said, re.I)
        if not about or " " not in said: continue
        if said in tables["en"]:
            if said in OUTCOMES: continue
            for language, table in tables.items():
                seen += 1
                require(said in table and not promises(table[said], language), f"{path}: no sentence promises a restart ({language}: {table.get(said)})")
        else:
            seen += 1
            require(not promises(said), f"{path}: no sentence promises a restart ({' '.join(said.split())[:160]})")
require(seen > 60, f"the sentences about the Neural Engine were found ({seen})")

if failures:
    for failure in failures:
        print("✗ " + failure, file=sys.stderr)
    sys.exit(1)
print("✓ Neural Engine work only through NeuralWork (Vision, the classifier, Kokoro), bounded and without task groups; "
      "one report for get_status and get_settings; nothing at launch; no service or API names in the words; administrator rights "
      "only in NeuralEngineRestart, started only by the two buttons' click; no check runs the real restart")
PYTHON
