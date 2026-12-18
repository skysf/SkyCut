import Foundation
import SrtFlowCore
import SrtFlowMCPKit
@testable import SrtFlowShared
@testable import SrtFlow

// The AI banner popover's receipt (edit receipt plan section 9, PR 2 part B), on real App objects through the real router:
// - the popover reads the whole round, `since` the round's starting point, through the AI's own read, and leaves the AI's
//   rolling baseline, its round and its jobs as they were (no AI call);
// - two readers, two ledger entries: a popover read never makes the AI's revision stale, the AI's next read never replaces
//   the popover's, `apply_fixes` takes only the AI's revision, and applying either makes the other stale;
// - the store reads only when the popover opens and the project changed since its last read, keeps the receipt until the next
//   round, cancels its read when the popover closes, and "Fix these" reads again after fixes landed;
// - the rows (ReceiptRows): problems first, four shown and the rest counted, each at the change's own time, a click landing a
//   second before it (never before 0), for spots and held fixes alike;
// - a Save As during the round: the starting point saved again in the new folder, so the receipt still lists the change;
// - a folder of versions changed under the same path (a link's file moved): no starting version until a save carries it.

@MainActor
func runPopoverChecks(_ checks: Checks, media: Media) async throws {
    let folder = try media.seededFolder("popover")
    var start = TimelineState()
    start.mainClips = [media.talkClip()]
    let project = try makeProject("Popover.skycut", in: folder, state: start)
    let session = "edit-receipt-popover-\(UUID())"
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    let access = AIAccessStore.shared, mode = access.mode
    defer {
        access.setMode(mode)
        AIProjectSessions.shared.release(project)
        _ = OpenProjects.shared.close(project)
    }
    let router = AIToolRouter(lines: AICallLines())
    func call(_ tool: MCPToolName, _ arguments: [String: JSONValue]) async -> JSONValue {
        var named = arguments
        named["project"] = .string(project.shortID)
        let request = MCPBridge.Request(tool: tool.rawValue, arguments: .object(named), client: "EditReceiptCheck", session: session)
        let result = await router.routeValidated(request, tool: tool, begin: { true }).result
        return (try? JSONValue.decode(Data((result["content"]?.arrayValue?.first?["text"]?.stringValue ?? "").utf8))) ?? result
    }
    let clip = { String(project.state.mainClips[0].id.uuidString.prefix(8)) }
    var tail: Double { project.state.mainClips[0].sourceStart + project.state.mainClips[0].sourceDuration }
    func aiRevision() async -> String {
        (await call(.getTimeline, ["changes": true]))["changes"]?["fixes"]?["revision"]?.stringValue ?? ""
    }

    access.setMode(.full)
    _ = await call(.getTimeline, ["changes": true])   // the rolling baseline: the untouched take
    _ = await call(.editClip, ["clip_id": .string(clip()), "source_out": 7.3])   // the round cuts inside "s2w2"
    let round = AISession.shared.round(for: project)
    guard let version = round.beforeVersion else {
        checks.require(false, "the round's starting point is saved as a version")
        return
    }
    let ai = await aiRevision()

    // The popover's read: the whole round, through the same read; no AI call, the rolling baseline untouched.
    let baseline = EditReceiptBaselines.shared.baseline(of: project)?.receipt
    let (changes, phase, jobs) = (round.changeCount, round.phase, AIJobs.shared.running.count)
    let popover = try await EditReceiptTool.read(project, since: version, reader: .popover)
    let popoverRevision = popover?.outcome.receipt.fixes?.revision ?? ""
    checks.require(popover?.outcome.receipt.fixes?.ready.count == 1 && popoverRevision != ai,
                   "the popover's read offers the fix under its own revision (\(popoverRevision), the AI's \(ai))")
    checks.require(EditReceiptBaselines.shared.baseline(of: project)?.receipt == baseline, "a popover read leaves the rolling baseline")
    checks.require(round.changeCount == changes && round.phase == phase && AIJobs.shared.running.count == jobs,
                   "and is no AI call: the round and the jobs stay as they were")

    // Two readers: the AI's revision is still current after the popover read; once it is applied the popover's is stale.
    let applied = await call(.editClips, ["apply_fixes": .string(ai)])
    checks.require(applied["fixed"]?.arrayValue?.count == 1 && tail >= 7.4 - 1e-6,
                   "the AI's revision still applies after a popover read (\(applied.encodedString().prefix(200)))")
    let stale = await EditFixApply.fromBanner(project, revision: popoverRevision)
    checks.require(stale == .refused(.staleRevision, why: stale.why, held: []), "applying the AI's fixes makes the popover's stale: \(stale)")
    _ = await call(.undo, ["steps": 1])

    // The AI's next read never replaces the popover's: the banner still applies the popover's, and apply_fixes only the AI's.
    let second = try await EditReceiptTool.read(project, since: version, reader: .popover)
    _ = await aiRevision()
    let wrong = await call(.editClips, ["apply_fixes": .string(second?.outcome.receipt.fixes?.revision ?? "")])
    checks.require(wrong.encodedString().contains("stale_revision") && abs(tail - 7.3) < 1e-6,
                   "apply_fixes takes only the AI's own revision (\(wrong.encodedString().prefix(200)))")
    let banner = await EditFixApply.fromBanner(project, revision: second?.outcome.receipt.fixes?.revision ?? "")
    checks.require(banner.fixed == 1 && tail >= 7.4 - 1e-6, "the AI's next read leaves the popover's fixes to the banner: \(banner)")
    _ = await call(.undo, ["steps": 1])

    try await checkStore(checks, project: project, round: round)
    try await checkSaveAsDuringRound(checks, media: media, session: session)
    try await checkFolderMovedUnderLink(checks, media: media, session: session)
}

/// Codex CXRCPT9 finding 2: a project reached through a symbolic link keeps its path when its file moves in Finder, but its
/// folder of versions follows what the path resolves to, where the round's end is saved as v1, the starting version's id. The
/// round then names no starting version and shows no receipt (never the end compared with itself) until a save that follows
/// the moved file carries the start into the folder of the new path and names it.
@MainActor
private func checkFolderMovedUnderLink(_ checks: Checks, media: Media, session: String) async throws {
    let real = try media.seededFolder("popover-link")
    let link = media.work.appendingPathComponent("popover-link-alias", isDirectory: true)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
    var start = TimelineState()
    start.mainClips = [media.talkClip()]
    let project = try makeProject("Linked.skycut", in: link, state: start)
    let started = project.state
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    defer {
        AIProjectSessions.shared.release(project)
        _ = OpenProjects.shared.close(project)
    }
    let clip = String(project.state.mainClips[0].id.uuidString.prefix(8))
    let request = MCPBridge.Request(tool: MCPToolName.editClip.rawValue,
                                    arguments: ["project": .string(project.shortID), "clip_id": .string(clip), "source_out": 7.3],
                                    client: "EditReceiptCheck", session: session)
    _ = await AIToolRouter(lines: AICallLines()).routeValidated(request, tool: .editClip, begin: { true })
    let round = AISession.shared.round(for: project)
    let first = ProjectVersionStore.for(project).folder
    try FileManager.default.moveItem(at: real.appendingPathComponent("Linked.skycut"), to: real.appendingPathComponent("Moved.skycut"))
    round.finishRound()   // its end saved in the folder the unchanged path now resolves to
    let store = RoundReceiptStore.of(project)
    store.open(project)
    let reads = store.shown?.reading == true
    store.close()
    let named = AIRoundVersions.statusJSON(project)["before_round_version"]
    checks.require(round.beforeVersion != nil && ProjectVersionStore.for(project).folder != first && named == nil && !reads
                   && !RoundReceiptStore.showsReceipt(round, in: project),
                   "another folder of versions under the same path: no starting version named, no receipt (\(named?.encodedString() ?? "none"))")
    checks.require(project.saveNow(), "a save follows the moved file")
    let carried = AIRoundVersions.statusJSON(project)["before_round_version"]?.stringValue
    let version = ProjectVersionStore.for(project).versions.first { $0.id == carried }
    checks.require(RoundReceiptStore.showsReceipt(round, in: project)
                   && version.map { ProjectVersionFiles.canonicalTimeline(ofFile: $0.url) == ProjectVersionFiles.canonical(started) } == true,
                   "a save that follows the moved file carries the start and names it (\(carried ?? "none"))")
}

/// Codex CXRCPT7 finding 1: the round's first edit in A, Save As B, the round ends, the popover opens. B's folder of versions
/// starts again at v1, which would be the round's end: the starting point is saved there again and named, so the popover lists
/// the change (never "no changes", the end compared with itself) and get_status names a version of B holding the start.
@MainActor
private func checkSaveAsDuringRound(_ checks: Checks, media: Media, session: String) async throws {
    let folder = try media.seededFolder("popover-save-as")
    var start = TimelineState()
    start.mainClips = [media.talkClip()]
    let project = try makeProject("Before Save As.skycut", in: folder, state: start)
    let started = project.state
    AIProjectSessions.shared.own(project, session: session, client: "EditReceiptCheck")
    defer {
        AIProjectSessions.shared.release(project)
        _ = OpenProjects.shared.close(project)
    }
    let clip = String(project.state.mainClips[0].id.uuidString.prefix(8))
    let request = MCPBridge.Request(tool: MCPToolName.editClip.rawValue,
                                    arguments: ["project": .string(project.shortID), "clip_id": .string(clip), "source_out": 7.3],
                                    client: "EditReceiptCheck", session: session)
    _ = await AIToolRouter(lines: AICallLines()).routeValidated(request, tool: .editClip, begin: { true })
    let round = AISession.shared.round(for: project)
    let firstSaved = ProjectVersionStore.for(project).versions.first { $0.id == round.beforeVersion }?.savedAt
    let saved = await project.saveAs(folder.appendingPathComponent("After Save As.skycut"), replacing: false)
    round.finishRound()
    let store = RoundReceiptStore.of(project)
    store.open(project)
    for _ in 0..<400 where store.shown?.reading != false { try? await Task.sleep(nanoseconds: 25_000_000) }
    let receipt = store.shown?.receipt
    checks.require(saved && (receipt?.counts.changed ?? 0) > 0,
                   "after a Save As the popover lists the round's change (\(receipt?.summary ?? "no receipt"))")
    store.close()
    let named = AIRoundVersions.statusJSON(project)["before_round_version"]?.stringValue
    let version = ProjectVersionStore.for(project).versions.first { $0.id == named }
    checks.require(version.map { ProjectVersionFiles.canonicalTimeline(ofFile: $0.url) == ProjectVersionFiles.canonical(started)
                                     && abs($0.savedAt.timeIntervalSince(firstSaved ?? .distantPast)) < 0.001 } == true,
                   "get_status names the round's start in the new folder, dated when it was first saved (\(named ?? "none"))")
}

/// The popover's store: when it reads, what it keeps, what it cancels, and "Fix these".
@MainActor
private func checkStore(_ checks: Checks, project: VideoEditProject, round: AIRound) async throws {
    round.finishRound()   // 30 s without calls: the round is over, its receipt can be shown
    let store = RoundReceiptStore.of(project)
    func settled() async -> RoundReceiptStore.Shown? {
        for _ in 0..<400 where store.shown?.reading == true { try? await Task.sleep(nanoseconds: 25_000_000) }
        return store.shown
    }
    store.open(project)
    checks.require(store.shown?.reading == true, "opening the popover starts a read")
    let first = await settled()
    checks.require(first?.receipt?.fixes?.ready.count == 1 && first?.receipt?.counts.needsLook ?? 0 > 0,
                   "the popover shows the round's receipt: the cut in the word, its fix ready")
    if let receipt = first?.receipt { checkRows(checks, receipt) }
    store.close()
    store.open(project)
    checks.require(store.shown?.reading == false, "opened again with the project as it was: no new read")

    // A change, then the popover opens: it reads again; closing it cancels that read (here still waiting for the project's
    // line), and nothing of it lands. The person's changes here touch no media (a title), so they hold back no fix.
    title(project, "One")
    let gate = Gate()
    let holder = Task { await AIToolRouter.shared.onProjectLine(project, tool: "hold") { await gate.wait() } }
    try? await Task.sleep(nanoseconds: 50_000_000)   // the holder is first on the line
    store.open(project)
    checks.require(store.shown?.reading == true && store.shown?.receipt == first?.receipt,
                   "a changed project reads again; the last receipt stays meanwhile")
    store.close()
    checks.require(store.shown?.reading == false, "closing the popover cancels its read")
    title(project, "Two")
    gate.open()
    await holder.value
    try? await Task.sleep(nanoseconds: 300_000_000)
    checks.require(store.shown?.receipt == first?.receipt, "and nothing of it lands")

    // "Fix these": the popover's fixes, then a read again; the round counts them.
    store.open(project)
    _ = await settled()
    let counted = round.fixedCount
    store.fix(project)
    for _ in 0..<400 where store.shown?.fixed == nil || store.shown?.reading == true {
        try? await Task.sleep(nanoseconds: 25_000_000)
    }
    checks.require(store.shown?.fixed?.fixed == 1 && round.fixedCount == counted + 1,
                   "Fix these applies the popover's fix and the round counts it (\(String(describing: store.shown?.fixed)))")
    checks.require(store.shown?.receipt?.fixes?.ready.isEmpty == true && store.shown?.after == project.state,
                   "then reads again: nothing left to fix")
    store.close()
    checks.require(store.shown?.fixed == nil, "what Fix these ended with goes when the popover closes")

    // The list the popover shows (Codex CXRCPT5, the ledger): the person's ⌘Z brings the word cut back with its fix ready.
    project.effectiveUndoManager?.undo()
    store.open(project)
    _ = await settled()
    try await checkShownList(checks, project: project, store: store, version: round.beforeVersion ?? "")
    _ = await settled()
    store.close()

    // A new round drops the last round's receipt.
    round.beginIfNeeded(project: project)
    title(project, "Three")
    round.noteChange()
    round.finishRound()
    store.open(project)
    checks.require(store.shown?.receipt == nil && store.shown?.reading == true, "a new round starts without the last one's receipt")
    _ = await settled()
    store.close()

    // A read still waiting its turn when another file is opened into the window reads nothing (the fresh review of round 2b: the
    // round's version id would be looked up in the new document's folder, and its fixes kept for that document).
    title(project, "Four")
    let late = Gate()
    let held = Task { await AIToolRouter.shared.onProjectLine(project, tool: "hold") { await late.wait() } }
    try? await Task.sleep(nanoseconds: 50_000_000)   // the holder is first on the line
    store.open(project)
    let waited = store.shown?.reading == true
    project.invalidateDocumentGeneration()
    late.open()
    await held.value
    _ = await settled()
    checks.require(waited && EditFixLedger.shared.latest(for: project, reader: .popover) == nil,
                   "a popover read still waiting when another document opened reads nothing for it")
    store.close()

    // Another file opened into the window keeps the short id and the round (Codex CXRCPT5 finding 6): the round is not the
    // new document's, so it shows no receipt and opening the popover reads nothing (its version id is the other folder's).
    project.invalidateDocumentGeneration()
    checks.require(!RoundReceiptStore.showsReceipt(round, in: project), "a round of the document before shows no receipt")
    store.open(project)
    checks.require(store.shown?.reading != true, "and opening the popover reads nothing for it")
    checks.require(AIRoundVersions.statusJSON(project)["before_round_version"] == nil,
                   "nor does get_status name its version as this document's round start")
    store.close()
}

/// "Fix these" applies the list the popover shows, bound at the click: a newer read landing while the click waits its turn
/// replaces that list, so nothing is applied, it says stale and reads again; a late read of an older document never replaces
/// the newer list.
@MainActor
private func checkShownList(_ checks: Checks, project: VideoEditProject, store: RoundReceiptStore, version: String) async throws {
    var tail: Double { project.state.mainClips[0].sourceStart + project.state.mainClips[0].sourceDuration }
    let shown = store.shown?.receipt?.fixes?.revision
    let gate = Gate()
    let holder = Task { await AIToolRouter.shared.onProjectLine(project, tool: "hold") { await gate.wait() } }
    try? await Task.sleep(nanoseconds: 50_000_000)   // the holder is first on the line
    store.fix(project)
    let newer = try await EditReceiptTool.read(project, since: version, reader: .popover)?.outcome.receipt.fixes?.revision
    gate.open()
    await holder.value
    for _ in 0..<400 where store.shown?.fixed == nil { try? await Task.sleep(nanoseconds: 25_000_000) }
    let outcome = store.shown?.fixed
    checks.require(shown != nil && newer != nil && newer != shown && outcome == .refused(.staleRevision, why: outcome?.why ?? "", held: [])
                   && abs(tail - 7.3) < 1e-6, "a click whose shown list was replaced applies nothing (\(String(describing: outcome)))")
    for _ in 0..<400 where store.shown?.reading == true { try? await Task.sleep(nanoseconds: 25_000_000) }
    let latest = EditFixLedger.shared.latest(for: project, reader: .popover)
    checks.require(store.shown?.receipt?.fixes?.revision == latest?.revision && latest?.revision != newer,
                   "then it reads again and shows the latest list (\(String(describing: latest?.revision)))")

    // A read of an older document landing late (a later receipt number, an older generation) leaves the newer list.
    guard let latest else { return }
    EditFixLedger.shared.record(.init(project: latest.project, generation: latest.generation - 1, receipt: latest.receipt + 1,
                                      revision: "\(latest.project)-r0", after: latest.after, canonical: latest.canonical,
                                      inputs: latest.inputs, ready: latest.ready, held: latest.held, report: latest.report),
                                reader: .popover)
    checks.require(EditFixLedger.shared.latest(for: project, reader: .popover)?.revision == latest.revision,
                   "a late read of an older document never replaces the newer list")
}

/// The person types a title (a change that touches no media).
@MainActor
func title(_ project: VideoEditProject, _ text: String) {
    _ = AIUndoGrouping.step(project.effectiveUndoManager) {
        project.perform { $0.textOverlays = [TextOverlay(text: text, timelineStart: 0, duration: 2, row: 0)] }
    }
}

/// The rows of the round's real receipt (the take cut inside "s2w2" at 7.3 s, the film's new end), of a receipt with six
/// spots in three groups, and of held fixes.
@MainActor
private func checkRows(_ checks: Checks, _ receipt: EditReceipt) {
    let (rows, _) = ReceiptRows.spots(receipt)
    let wordSpot = receipt.spots.first { $0.kinds.contains(.clippedWord("s2w2", maybe: false)) }
    checks.require(rows.first?.text == ReceiptWords.reason(.clippedWord("s2w2", maybe: false))
                   && abs((rows.first?.time ?? 0) - 7.3) < 1e-6 && abs((rows.first?.landing ?? 0) - 6.3) < 1e-6
                   && wordSpot.map { abs($0.from - (rows.first?.time ?? 0)) > 0.5 } == true,
                   "the word cut's row shows its own time, not the spot's start, and lands a second before (\(rows))")

    func spot(_ at: Double, _ reason: SpotReason) -> Spot {
        Spot(from: max(0, at - 1), to: at + 1, reasons: [reason.text], marks: [SpotMark(reason: reason, at: at)])
    }
    // As read back from JSON (only the listed spots, the rest counted): four rows, problems first, the rest counted.
    var made = receipt
    made.allSpots = []
    made.spots = [spot(0.4, .edited(track: "V1", sound: false)), spot(5, .cut(track: "V1", verdicts: [.unverified])),
                  spot(9, .clippedWord("w9", maybe: false)), spot(13, .moved(track: "A2", sound: true, shift: 0.5)),
                  spot(17, .sync(.drift)), spot(21, .sync(.unverified))]
    made.moreSpots = 3
    let listed = ReceiptRows.spots(made)
    checks.require(listed.rows.map(\.time) == [9, 17, 5, 21] && listed.more == 5,
                   "four rows, problems first, then unverified, each by time; the rest counted (\(listed.rows.map(\.time)), \(listed.more))")
    made.spots = [spot(0.4, .clippedWord("w0", maybe: true))]
    made.moreSpots = 0
    checks.require(ReceiptRows.spots(made).rows.first.map { $0.time == 0.4 && $0.landing == 0 } == true,
                   "a change near the start shows its time and lands at 0")
    // As made (every spot kept, Codex CXRCPT5): a word cut past the listed spots leads, and nothing is counted twice.
    made.spots = [spot(0.4, .edited(track: "V1", sound: false)), spot(5, .cut(track: "V1", verdicts: [.unverified]))]
    made.allSpots = made.spots + [spot(30, .clippedWord("w30", maybe: false))]
    made.moreSpots = 1
    let ranked = ReceiptRows.spots(made)
    checks.require(ranked.rows.map(\.time) == [30, 5, 0.4] && ranked.more == 0,
                   "a word cut past the listed spots leads; none counted twice (\(ranked.rows.map(\.time)), \(ranked.more))")
    let alike = Spot(from: 0, to: 3, reasons: [SpotReason.replacedSound(.needsLook).text],
                     marks: [SpotMark(reason: .replacedSound(.unverified), at: 1), SpotMark(reason: .replacedSound(.needsLook), at: 2)])
    checks.require(ReceiptWords.reasons(alike) == ReceiptWords.reason(.replacedSound(.needsLook)),
                   "two kinds that read alike are said once in a row's help (\(ReceiptWords.reasons(alike)))")
    let held = ReceiptRows.held([HeldFix(id: "f1", kind: .cutIntoPause, track: "V1", at: 45.2, clip: "b", reason: .handsOff),
                                 HeldFix(id: "f2", kind: .clickFade, track: "A1", at: 0.3, clip: "c", reason: .handsOff)])
    checks.require(held.map(\.time) == [45.2, 0.3] && abs(held[0].landing - 44.2) < 1e-9 && held[1].landing == 0,
                   "a held fix's row shows the fix's own time and lands a second before, never before 0 (\(held))")
}

/// Holds the project's line until opened.
@MainActor
final class Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
