import Foundation
import SrtFlowMCPKit

// MARK: - 联动的结果怎么报给 AI
//
// 管什么：一次改动之后联动（docs/architecture/timeline-linkage.md）挪了几样、删了几样，在工具结果里带一笔 `linkage`：
// AI 看得见「删了一段，它上面的三句字幕也没了、后面的两段文字跟着前移了」，不用再 get_timeline 对一遍。
// 字幕另报三样（规矩 12，2026-10-15）：底下有画面被剪掉、收短了的（字里可能还留着剪掉的词，`shortened_subtitles`），
// 说的话被删掉 / 裁掉、跟着没了的有几句（`deleted_subtitles`：只报 deleted 一个数 AI 会以为删了段），
// 和底下的段整个没了又不是真删所以留在原地的（`left_subtitles`，少见）—— 人在时间线上一眼看得见，AI 只能从这里知道。
// Clips moved before 0:00 with their picture lost their head to stay in sync (`trimmed_heads`, 2026-11-17): a J cut's lead-in is
// shorter afterwards, which the AI cannot see.
// Translations kept whole because a line they translate is tied to a code shot's moment (`kept_translations`, 2026-12-19): not among the left
// ones, which the AI is told to delete when they no longer belong.
// Items tied to a code shot's moment that followed it (`followed`), and the ones whose moment moved but which stayed, with why
// (`not_followed`: before_start, voice_over_voice, moment_unknown; code-shots plan 6.4), read from the final placement.
// 什么都没动就不带（开关关着、或者这次没碰主轨的画面）。
// 不管什么：联动本身（`TimelineLinkage`）、开关（`get_timeline` 的 `linkage` 字段报着）。

enum AILinkageReport {
    /// `ids`：改完之后的工程的短 id（收短了、留在原地的字幕都还在）。
    static func json(_ report: TimelineLinkage.Report, ids: AIShortIDs) -> JSONValue? {
        guard !report.isEmpty else { return nil }
        var entry: [String: JSONValue] = [:]
        if report.moved > 0 { entry["moved"] = .number(Double(report.moved)) }
        if report.deleted > 0 { entry["deleted"] = .number(Double(report.deleted)) }
        // `moved` counts rule 14's moves too: V1's rules moved something only past those (sync_voiceover runs rule 14 alone).
        var notes = report.moved > report.followed.count || report.deleted > 0
            ? ["Linkage is on: items on other tracks followed the V1 clips they sit on."] : []
        if !report.shortenedCues.isEmpty {
            entry["shortened_subtitles"] = list(report.shortenedCues, ids)
            notes.append("Shortened subtitles lost part of the speech under them; their text may still have the cut words: check with get_subtitles.")
        }
        if report.deletedCues > 0 {
            entry["deleted_subtitles"] = .number(Double(report.deletedCues))
            notes.append("Deleted subtitles sat on speech that was deleted or trimmed away.")
        }
        if !report.leftCues.isEmpty {
            entry["left_subtitles"] = list(report.leftCues, ids)
            notes.append("Left subtitles sat on picture that is gone without a delete, so they stayed where they were: delete them with delete_items if they no longer belong.")
        }
        if !report.keptCues.isEmpty {
            entry["kept_translations"] = list(report.keptCues, ids)
            notes.append("Translations in kept_translations stayed whole where they were, although V1 was trimmed, sped up or deleted under them: a line they translate is tied to a code shot's moment and stays.")
        }
        if !report.trimmedHeads.isEmpty {
            // Pushed before 0:00 with their picture (a J cut's lead-in): trimmed to stay in sync, not clamped (LinkageHeadTrims).
            entry["trimmed_heads"] = .array(report.trimmedHeads.map { (id: ids.short($0.key), seconds: $0.value) }
                .sorted { $0.id < $1.id }
                .map { .object(["id": .string($0.id), "seconds": AIFormat.seconds($0.seconds)]) })
            notes.append("Clips in trimmed_heads were moved before 0:00 with the V1 clip they belong to: their first seconds were cut so they stay in sync with it (a J cut's lead-in is shorter now).")
        }
        if !report.followed.isEmpty {
            entry["followed"] = list(report.followed, ids)
            notes.append("Items in followed are tied to a code shot's moment and moved with it.")
        }
        if !report.notFollowed.isEmpty {
            entry["not_followed"] = .array(report.notFollowed.map { (id: ids.short($0.key), why: $0.value) }.sorted { $0.id < $1.id }
                .map { .object(["id": .string($0.id), "why": .string($0.why)]) })
            notes.append("Items in not_followed are tied to a moment that moved, but stayed where they were (why: before_start, "
                + "voice_over_voice or moment_unknown); nothing was trimmed. Move them yourself if they should follow.")
        }
        entry["note"] = .string(notes.joined(separator: " "))
        return .object(entry)
    }

    private static func list(_ cues: Set<UUID>, _ ids: AIShortIDs) -> JSONValue {
        .array(cues.map { ids.short($0) }.sorted().map { .string($0) })
    }

    /// 磁吸这次把 V1 排紧挪了几段（结果里的 `magnet`）：AI 没动 V1、V1 却变了的时候，它要知道是这个工程的磁吸开着
    ///（2026-10-02 南极工程：AI 只看到「联动挪了 97 样」，查了半天才发现整条 V1 被合拢了）。
    static func magnet(_ report: TimelineLinkage.Report) -> JSONValue? {
        guard report.magnetPacked > 0 else { return nil }
        return .object([
            "moved": .number(Double(report.magnetPacked)),
            "note": .string("The V1 magnet is on in this project: V1 clips were closed up after this edit."),
        ])
    }
}
