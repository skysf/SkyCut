import Foundation
import SrtFlowMCPKit

// The paid steps the editing rules point at, pinned where they live (2026-12-02, MCP-41; fix round 1 after Codex CXE1).
// Shared rules 11 and 13 send the AI to skycut_guide topic=paid before the first paid call and to add_voiceover's
// paid_confirmation section before the first cloud voiceover, so every step they used to spell out must be stated there: a guide
// rewrite that dropped one would leave it stated nowhere. Covered here: how each paid tool gives its price (only the tools whose
// schema has quote_only quote on their own; the others price when called), that only needs_confirmation waits for the user, the
// draft, the identical-request reminder and question, the hard limit; add_voiceover's first answer, quote, relay, voice-building
// step and scoped fallback; a wish that names no setting (generate_media) and voice design under a standing consent.
// Not here: the shared rules' own wording (RecipeContractChecks), the budget scans of these texts (RecipeTextScan, run on
// recipePaidGuideTexts by RecipeContractChecks), the gate itself (SkyStudioJobGate's checks). docs/architecture/ai-control-mcp.md
// section 4, item 32.

func runRecipePaidGuideChecks() {
    let paid = MCPGuideTopics.topic(named: "paid")?.sections.map(\.text).joined(separator: "\n\n") ?? ""
    let steps = [
        ("call get_status models=true model=<id>", "one model's record instead of the whole catalogue (SMK580)"),
        ("Tell the user the price before or as the work starts", "the price comes first"),
        ("quote_only=true", "the exact price"), ("report that quote before submitting", "a quote is reported before submitting"),
        ("Submit only when the user asked for the thing to be made", "only a request to make it submits"),
        ("in full_access, go on after reporting it", "full access goes on after reporting it"),
        ("when they only asked what it costs, stop after telling the price", "a price-only question stops after the price"),
        ("relay those credits at once", "credits from a tool that prices when called are relayed at once"),
        ("say it cannot be priced without starting it instead of calling it", "a price question never starts paid work"),
        ("are what is reserved now, and get_job reports the final charge", "a new narration's credits are its reservation"),
        ("prices them only after its job_id comes back", "generate_missing is priced after its job_id comes back"),
        ("Wait for a reply only when SkyCut returns needs_confirmation", "only needs_confirmation waits for the user"),
        ("Stop on daily_budget_exceeded", "the hard limit stops the work"),
        ("the others stay at the draft defaults", "a named setting leaves the rest at the draft"),
        ("draft video that way (leave resolution out)", "drafting video by default"),
        ("remake only the shots you keep", "remaking only the kept shots"),
        ("pick a specification and report its quote", "a wish that names no setting is quoted, not asked in every mode"),
        ("from the 2nd in a row the result says which one it is", "the identical-request reminder"),
        ("the 5th returns needs_confirmation", "the identical-request question"),
        ("no token gets past it", "no token passes the daily limit"),
        ("daily_budget_exceeded and nothing starts", "nothing starts over the limit"),
        ("used only after their yes", "set_settings raises it only on the user's yes"),
        ("Never split or reshape a request", "no splitting to get under it")
    ]
    for (phrase, step) in steps {
        check(paid.contains(phrase), "the paid guide topic states \(step): \"\(phrase)\"")
    }
    quotingChecks(paid)
    quoteResultChecks()
    voiceoverGuideChecks()
    approvalWordingChecks()
}

/// The two quote_only results say what the paid topic says (fix round 2, Codex CXE2): submit only when the user asked for it to be
/// made; a price-only question stops after the price. The tools are App code this binary does not compile, so their result text is
/// read from the source; scripts/check-voice-recovery.sh runs generate_media's quote for real (PaidToolEntryChecks).
private func quoteResultChecks() {
    let sentence = "Submit (quote_only=false) only if the user asked for it to be made; if they only asked what it costs, stop after telling the price."
    for file in ["Sources/SrtFlow/SkyStudio/SkyStudioGenerateTool.swift", "Sources/SrtFlow/SkyStudio/SkyStudioCharacterManageTool.swift"] {
        let source = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        check(source.contains("\"status\": \"quoted\"") && source.contains(sentence),
              "\(file): its quote_only result says to submit only when the user asked for it to be made and to stop after the price otherwise")
    }
}

/// The guide texts the paid steps moved to: the paid topic and add_voiceover's written sections (its fields sections come from
/// the schema). RecipeContractChecks runs the budget scans on them as on the recipes.
func recipePaidGuideTexts() -> [(String, String)] {
    let paid = (MCPGuideTopics.topic(named: "paid")?.sections ?? []).map { ("guide topic=paid", $0.text) }
    let voiceover = MCPGuideTopics.topic(for: .addVoiceover).sections.filter { !$0.name.hasPrefix("fields") }
        .map { ("guide topic=add_voiceover section=\($0.name)", $0.text) }
    return paid + voiceover
}

/// How each paid tool gives its price follows its schema: the sentence about quote_only names exactly the paid tools that take it,
/// the next one exactly the rest, which price when called and return credits or needs_confirmation. Giving a tool quote_only, or
/// adding a paid tool, turns this red until the paid topic says how its price is known.
private func quotingChecks(_ paid: String) {
    let quoting = recipePaidTools.filter { $0.definition.json["inputSchema"]?["properties"]?["quote_only"] != nil }
    let sentences = recipeSentences(paid)
    func named(_ marker: String) -> [String]? {
        sentences.first { $0.contains(marker) }.map { sentence in recipeToolList(recipePaidTools.filter { recipeNames($0.rawValue, in: sentence) }) }
    }
    checkEqual(named("take quote_only=true"), recipeToolList(quoting),
               "the paid topic names exactly the paid tools whose schema has quote_only as the ones that quote before submitting")
    checkEqual(named("have no quote_only"), recipeToolList(recipePaidTools.subtracting(quoting)),
               "the paid topic names exactly the other paid tools as the ones that price when called")
}

/// add_voiceover: the first answer sends the AI to paid_confirmation before its first cloud voiceover (old rule 13 explained the
/// voice-building step up front); that section has the quote, the relay and the voice-building step; voices scopes the fallback.
private func voiceoverGuideChecks() {
    let first = MCPGuide.answer(topic: "add_voiceover", section: nil)
    let overview = first["text"]?.stringValue ?? ""
    check(overview.contains("before the first one, read section=paid_confirmation")
          && overview.contains("voice_enroll job whose credits build the voice, not the narration"),
          "add_voiceover's first answer sends the AI to section=paid_confirmation and names the voice-building step")
    check(first["next_step"]?.stringValue?.contains("Before the first Sky Studio voiceover, read only section=paid_confirmation") == true,
          "add_voiceover's first answer's next_step reads paid_confirmation before the first cloud voiceover")
    let topic = MCPGuideTopics.topic(for: .addVoiceover)
    func section(_ name: String) -> String { topic.sections.first { $0.name == name }?.text ?? "" }
    let fee = section("paid_confirmation")
    for phrase in ["quotes the whole script once", "reserves that much against the daily credit limit",
                   "Tell the user the credits in the result", "the final charge from get_job (credits_charged)",
                   "so the batches and the charge can change", "prices the missing batches only after its job_id comes back",
                   "switch to a local voice only if they ask"] {
        check(fee.contains(phrase), "add_voiceover's paid_confirmation section says \"\(phrase)\" (moved from shared rule 13)")
    }
    check(recipeVoiceoverCoversEnrolment(fee), "add_voiceover's paid_confirmation section says a voice_enroll or already_building "
          + "result is the voice-building step: follow next_step, its credits build the voice, not the narration")
    let fallback = recipeBlocks(section("voices")).filter { $0.contains("role falls back to a local voice") }
    check(!fallback.isEmpty && fallback.allSatisfy { $0.contains("before anything is paid") && $0.contains("voice.note")
        && $0.range(of: #"\brefuses\b"#, options: .regularExpression) != nil && $0.contains("the voice does not change") },
          "add_voiceover's voices section scopes the local fallback: before anything is paid, voice.note says why, and a "
          + "request Sky Studio refuses returns that error and keeps the voice (SkyStudioVoiceoverStart.refusal)")
}

/// A wish that names no setting (generate_media) and voice design under a standing consent wait for the user only where SkyCut
/// returns needs_confirmation (SkyStudioJobGate.decide asks about the draft only in ask_for_approval mode; voiceOneTime skips the
/// question in full access with the standing voice consent), as the paid topic says.
private func approvalWordingChecks() {
    let spending = MCPGuideTopics.topic(for: .generateMedia).sections.first { $0.name == "spending" }?.text ?? ""
    for phrase in ["report its quote before submitting; in full_access go on after reporting it", "wait for the user's reply"] {
        check(spending.contains(phrase), "generate_media's spending section says \"\(phrase)\"")
    }
    check(!spending.contains("quote it and ask"), "generate_media's spending section does not ask about a wish in every mode")
    let design = MCPGuideTopics.topic(for: .manageVoices).sections.first { $0.name == "design" }?.text ?? ""
    for phrase in ["in full access without the standing voice consent, it comes back with needs_confirmation",
                   "In full access with that consent the design starts at once",
                   "The 5th identical design in a row asks once even with that consent"] {
        check(design.contains(phrase), "manage_voices' design section says \"\(phrase)\"")
    }
}
