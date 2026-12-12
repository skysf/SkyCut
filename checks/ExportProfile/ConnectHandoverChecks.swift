import Foundation
import Security
@testable import SrtFlow

// One-click «Connect Sky Studio», review round 3 of PR #604 (Codex CXCONNECT1R3), with real App objects: the runner on the real
// SkyStudioAccount, the daily key's writes replaced (ConnectAccountWrites: a faked item that checks the content and the generation a
// write names, as the keychain jobs do) and Connect's routes faked (ConnectAccountHTTP):
// 1. a paste is recorded for Connect only once the keychain stored it: a key SkyCut refuses, a save the user cancels or the
//    keychain refuses record nothing; a stored one is recorded once, with the item already holding it;
// 3. the launch's retry of a delete Disconnect could not do never deletes the very key re-pasted: a paste landing before the
//    retry's delete makes it refuse (a write since the generation it named), and a retry starting right after a paste's job finds
//    no mark (the paste dropped it in that job);
// 4. Connect finishes that older delete before it records the daily item (silent, then from the click), so the attempt records
//    «absent» and a later retry (a restart) cannot make its promote stale; refused from the click too: nothing starts, the line
//    says why, the old key stays out of daily use, and a paste still works.
// Runs inside ConnectAccountChecks (the account on PlanSkyStudio's key) and leaves the daily key as it found it. Never the user's
// keychain, never the network.
extension ConnectAccountChecks {
    static func handover(writes: ConnectAccountWrites, require: (Bool, String) -> Void) async {
        await pasteRecordedOnceWritten(writes: writes, require: require)
        await retryNeverDeletesARepaste(writes: writes, require: require)
        await connectFinishesTheDeadKey(writes: writes, require: require)
    }

    private static var mark: String? { SkyStudioAccount.sharedDefaults.string(forKey: SkyStudioAccount.deadKeyPendingKey) }

    private static func setMark(_ key: String) {
        SkyStudioAccount.sharedDefaults.set(SkyStudioConnectFlow.keyMark(key), forKey: SkyStudioAccount.deadKeyPendingKey)
    }

    /// Finding 1: what the item held each time a paste was recorded.
    private static func pasteRecordedOnceWritten(writes: ConnectAccountWrites, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        let other = "sk-" + String(repeating: "Q", count: 43)
        final class Recorded { var held: [String?] = [] }
        let recorded = Recorded()
        let record: @MainActor () -> Void = { recorded.held.append(writes.daily) }
        await account.saveKey("not a key", written: record)
        writes.saveAnswers = [.needsPermission, .failed(-25293)]   // the user cancelled the keychain's dialog; the keychain refused
        await account.saveKey(other, written: record)
        await account.saveKey(other, written: record)
        require(recorded.held.isEmpty && writes.daily == PlanSkyStudio.key,
                "a paste refused, cancelled or invalid records nothing for Connect: \(recorded.held)")
        await account.saveKey(PlanSkyStudio.key, written: record)
        require(recorded.held == [PlanSkyStudio.key], "a stored paste is recorded once, with the item already holding it: \(recorded.held)")
    }

    /// Finding 3: the key a Disconnect could not delete, pasted again (the same key) around the launch's retry.
    private static func retryNeverDeletesARepaste(writes: ConnectAccountWrites, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        let same = PlanSkyStudio.key
        writes.daily = same
        setMark(same)
        writes.beforeRemove = { await SkyStudioAccount.shared.saveKey(same) }   // lands after the retry read the mark
        await account.retryDeadKeyDelete()
        writes.beforeRemove = nil
        var read = await SkyStudioKey.keyWithoutPrompt()
        require(writes.daily == same && read == .key(same) && account.hasKey && mark == nil,
                "a paste of the same key before the retry's delete: the delete refuses, the pasted key stays in use: \(read)")
        setMark(same)
        writes.afterSave = { await SkyStudioAccount.shared.retryDeadKeyDelete() }   // right after the paste's job, before the account goes on
        await account.saveKey(same)
        writes.afterSave = nil
        read = await SkyStudioKey.keyWithoutPrompt()
        require(writes.daily == same && read == .key(same) && account.hasKey && mark == nil,
                "a retry right after a paste's job finds no mark (dropped in that job): the pasted key stays: \(read)")
    }

    /// Finding 4: a Disconnect the keychain refused left the old key in the item (out of daily use, marked); then Connect.
    private static func connectFinishesTheDeadKey(writes: ConnectAccountWrites, require: (Bool, String) -> Void) async {
        let account = SkyStudioAccount.shared
        ConnectAccountHTTP.install()
        defer { ConnectAccountHTTP.uninstall() }
        let dead = "sk-" + String(repeating: "Y", count: 43)
        writes.daily = dead
        setMark(dead)
        await SkyStudioKey.cache.refuseStoredKey(true)
        writes.removeAnswers = [.failed(errSecInteractionNotAllowed)]   // silently the keychain would ask
        ConnectAccountHTTP.approved = false
        let runner = SkyStudioConnect(account: account, services: ConnectAccountHTTP.services())
        let removals = writes.removals.count, promotes = writes.promotes.count
        runner.connect()
        let waiting = await PlanRouter.until(seconds: 5) { if case .waiting = runner.phase { return true }; return false }
        let made = Array(writes.removals.dropFirst(removals))
        require(waiting && made.map(\.silent) == [true, false] && made.map(\.expected) == [.of(dead), .of(dead)] && writes.daily == nil
                    && mark == nil,
                "Connect finishes the older Disconnect's delete first (silent, then from the click), then records the item: \(made)")
        await account.retryDeadKeyDelete()   // a restart's launch retry now: nothing is left for it
        ConnectAccountHTTP.approved = true
        let connected = await PlanRouter.until(seconds: 10) { runner.phase == .idle && runner.keyOrigin == .origin(.connect) }
        ConnectAccountHTTP.approved = false
        require(connected && writes.promotes.dropFirst(promotes).first?.daily == .absent && writes.daily == PlanSkyStudio.key,
                "the attempt recorded «absent»: promoted after a later retry, never stale or revoked: \(writes.promotes)")

        writes.daily = dead
        setMark(dead)
        await SkyStudioKey.cache.refuseStoredKey(true)
        writes.removeAnswers = [.failed(errSecInteractionNotAllowed), .failed(-25293)]   // refused from the click too
        let refused = SkyStudioConnect(account: account, services: ConnectAccountHTTP.services())
        refused.connect()
        let ended = await PlanRouter.until(seconds: 5) { refused.phase == .idle && refused.outcome != nil }
        let out = await SkyStudioKey.keyWithoutPrompt()
        require(ended && refused.outcome == .removeRefused(-25293) && writes.daily == dead && out == .missing
                    && mark == SkyStudioConnectFlow.keyMark(dead),
                "refused from the click too: nothing starts, the line says why, the old key stays out of use: \(String(describing: refused.outcome))")
        await account.saveKey(PlanSkyStudio.key, written: refused.pasteReplacedKey)
        let back = await SkyStudioKey.keyWithoutPrompt()
        require(back == .key(PlanSkyStudio.key) && account.hasKey && mark == nil, "a paste still works meanwhile: \(back)")
        // A Connect that went on where it should not (a failed check) is never left waiting for the checks after these.
        for left in [runner, refused] { if case .waiting = left.phase { left.cancel() } }
    }
}
