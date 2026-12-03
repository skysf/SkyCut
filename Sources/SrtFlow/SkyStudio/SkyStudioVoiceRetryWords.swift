import Foundation

// MARK: - What the AI is told when a paid voice step did not happen (pure)
//
// What it covers: get_job's next step after a voice design or a voice's MiniMax version was not made (Sky Studio named a new price,
// the job failed and was refunded, or SkyCut followed it after a restart), in the AI's English. One place for three rules (MCP-41 fix
// round 4, Codex CXE4: these texts said a new call "quotes the current price and asks the user again" and offered a plain resume to
// be asked the price, while in full access with the standing voice consent that call reserves and starts at once):
// - a price-only question is answered from the result (credits_now when Sky Studio named a new price, one_time for a fee still open)
//   or said to need a start: none of these steps has quote_only;
// - a new call only when the user asked to go ahead;
// - what that call does, as SkyStudioJobGate.voiceOneTime decides: ask mode, and full access without the standing voice consent, ask
//   first with the price; full access with it starts at once (a design asks again on the 5th identical one in a row).
// What it does not cover: deciding anything (SkyStudioJobGate, SkyStudioVoiceStanding), running the job (SkyStudioVoiceLibraryJob).
// Rules: docs/architecture/voice-library.md section 10, item 5.

enum SkyStudioVoiceRetryWords {
    /// What a new call does in each permission mode; `starts` is what it does without asking ("designs the voice").
    static func asks(_ starts: String) -> String {
        "it asks them first with the current price, except in full access with the standing voice consent on record, where it "
            + starts + " at once"
    }

    /// The new price Sky Studio named (price_changed), when it did.
    static func changed(_ newPrice: Double?) -> String {
        newPrice.map { "Sky Studio's price changed to \(SkyStudioCredits.amount($0)) (credits_now) and nothing was charged. " } ?? ""
    }

    /// A price-only question: the new price when Sky Studio named one, else that it cannot be priced without starting it.
    static func priceOnly(_ newPrice: Double?) -> String {
        "If the user only asks what it costs now, "
            + (newPrice == nil ? "say it cannot be priced without starting it." : "tell them credits_now and call nothing.")
    }

    /// manage_voices design did not happen.
    static func design(newPrice: Double?) -> String {
        changed(newPrice) + "No voice was designed. Tell the user. " + priceOnly(newPrice) + " Call manage_voices action=design again "
            + "only if they want to go ahead: " + asks("designs the voice") + " (the 5th identical design in a row asks even then). "
            + "Never reuse the old confirm_token."
    }

    /// The MiniMax version add_voiceover needed before narrating was not built. `noFeeModel`: what the script reads with if the fee is
    /// skipped (nil when there is nothing to skip to: skip_one_time would be refused); `exists`: Sky Studio has that version already,
    /// which answers a price question by itself (no call named: a narration is paid reading, fix round 5, CXE5).
    static func enrol(newPrice: Double?, noFeeModel: String?, exists: Bool) -> String {
        if exists { return "The voice already has its MiniMax version for this language; nothing was charged and nothing was narrated yet." }
        return changed(newPrice) + "The MiniMax version was not built and nothing was narrated. Tell the user. " + priceOnly(newPrice)
            + " Call add_voiceover again with the same lines and voice only if they want to go ahead: " + asks("builds the version")
            + (noFeeModel.map { "; or, to read now with \($0) without the fee, pass skip_one_time=true" } ?? "")
            + ". Never reuse the old confirm_token."
    }

    /// A narration's fallback fee whose MiniMax version was not built: the question stays open in the recovery file at `one_time`.
    static func fallback(file: String, newPrice: Double?) -> String {
        changed(newPrice) + "The MiniMax version was not built, so the one-time fee question (one_time, at the current price) is still "
            + "open. Tell the user. If they only ask what it costs now, tell them one_time's credits and call nothing. Only if they want "
            + "to go ahead: add_voiceover resume=\(file) recovers what exists, then " + asks("builds the version")
            + "; or resume=\(file) skip_one_time=true retries the missing parts with the same model. Never reuse the old confirm_token "
            + "or send the original lines again."
    }

    /// The rest of a narration fallback fee's step for after a restart (kept with the order): the fee question was cleared when Sky
    /// Studio accepted the order, so a plain resume recovers what exists and generate_missing brings the fee back where it is needed.
    static func fallbackAfterRestart(file: String) -> String {
        "add_voiceover resume=\(file) recovers what exists, and its get_job says what is left: resume=\(file) generate_missing=true "
            + "retries the missing parts with the same model, and where the fee is needed again " + asks("builds the version")
            + ". If they only ask what it costs now, tell them credits_now when this result has it, else say it cannot be priced "
            + "without starting it. Never send the original lines again."
    }

    /// A MiniMax version SkyCut followed after a restart (the call that started it is gone) and that was not built. Its narration may
    /// have stopped part-way (an order saved before failure steps were kept), so sending the lines again is never offered for it.
    static func enrolAfterRestart(newPrice: Double?) -> String {
        changed(newPrice) + "The MiniMax version was not built. Tell the user. " + priceOnly(newPrice) + " Only if they want to go "
            + "ahead: for a narration that stopped part-way, resume it from its recovery file (never send its lines again); otherwise "
            + "call add_voiceover again with the same lines and voice. When the version is still needed, " + asks("builds the version")
            + ". Never reuse the old confirm_token."
    }

    /// A design SkyCut lost the outcome of after sending it: the order and its reservation are kept (SkyStudioVoiceLibraryOrders
    /// .unresolved) and, with a job id, followed at the next key read; a new design is a new order and a second charge (fix round 5,
    /// Codex CXE5).
    static func designPending(followed: Bool) -> String {
        "SkyCut lost this design's outcome after sending it, so Sky Studio may still make it and charge for it: the reservation is kept"
            + (followed ? " and SkyCut follows the order (GET only) the next time it reads the Sky Studio key, at its next start or account check" : "")
            + ". Tell the user. Do not design it again (a new design is a second paid order): list_voices include=mine shows the voice "
            + "once it is made; design again only once this order is known to have failed without a charge or been refunded."
    }

    /// What to do once the user has added Sky Studio credits after a balance refusal, when the caller gave no next step.
    static func afterTopUp(design: Bool) -> String {
        design
            ? "call manage_voices action=design again (" + asks("designs the voice") + ")"
            : "resume the narration from its recovery file if it stopped part-way (never send its lines again), else call add_voiceover "
                + "again with the same lines and voice (when the version is still needed, " + asks("builds the version") + ")"
    }
}
