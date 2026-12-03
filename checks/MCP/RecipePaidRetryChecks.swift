import Foundation
import SrtFlowMCPKit

// MCP-41 fix round 4 (Codex CXE4, 2026-12-03): the class of text an AI reads on its own and follows into a paid call the user did not
// ask for, or into a call SkyCut then refuses. Checked as a class where the rule is mechanical, pinned where the text lives otherwise.
// - An official film submission needs quote_only=false, quote_token, seam_review and a stable idempotency_key (a film call without a
//   key is refused before anything else, SkyStudioOfficialGenerateTool): every text that says to submit with a quote_token names the
//   key and none offers leaving it out; the tool list says quote_token is only for a shot the user asked to be made.
// - A paid tool's parameter that says something asks first names ask_for_approval, the only mode that asks about the draft
//   (SkyStudioJobGate.decide): "Upgrades need approval" sent full access straight into a paid job. One that says to submit or pass
//   something says it is only for what the user asked.
// - A paid voice step that did not happen (SkyStudioVoiceRetryWords): no App text claims a new call asks without the exception for
//   full access with the standing voice consent, and none offers a call as the way to learn the price.
// - No text promises a quote first for a tool that prices only when it starts; the recovery guide says what a plain resume can pay for.
// The App's sources are read as text (comments dropped: SwiftSourceText). Behaviour with real App objects is in
// scripts/check-voice-recovery.sh (OfficialFilmRunChecks, LibraryOrderChecks, LibraryChecks, LibraryRestartChecks, FallbackFeeChecks).

func runRecipePaidRetryChecks() {
    runSwiftSourceTextChecks()
    let app = SwiftSourceText.app
    officialKeyChecks(app)
    parameterChecks()
    voiceRetryChecks(app)
    freeQuoteChecks(app)
    guidePins()
    roundFiveChecks(app)
}

/// What an official film submission needs (SkyStudioOfficialGenerateTool: the key at the top, the token and review in submit).
private let filmSubmissionKeys = ["quote_only=false", "quote_token", "seam_review", "idempotency_key"]

private func submits(_ text: String) -> Bool {
    text.range(of: #"\b(submit|Submit|pass|repeat this request|repeat the unchanged request)\b|quote_only=false"#, options: .regularExpression) != nil
}

private func officialKeyChecks(_ app: [SwiftSourceText.File]) {
    let official = app.first { $0.name == "SkyStudioOfficialGenerateTool.swift" }?.texts ?? []
    let quote = official.filter { $0.hasPrefix("Submit (quote_only=false) only if the user asked for it to be made") }
    let missing = official.filter { $0.hasPrefix("First obtain an official quote") }
    check(quote.count == 1 && missing.count == 1, "the official quote result and the submit-without-token error are each found once")
    for (label, text) in [("the official quote result", quote.first ?? ""), ("the submit-without-token error", missing.first ?? "")] {
        let absent = filmSubmissionKeys.filter { !text.contains($0) }
        check(absent.isEmpty, "\(label) names every key a film submission needs (missing: \(absent.joined(separator: ", ")))")
    }
    // The class: every App text that says to submit with a quote_token names the stable key and never offers leaving it out.
    for file in app {
        for text in file.texts where text.contains("quote_token") && submits(text) {
            check(text.contains("idempotency_key") && !text.contains("without idempotency_key"),
                  "\(file.name): a text that submits with quote_token names idempotency_key and never leaves it out: \(text.prefix(160))")
        }
    }
    // The same in film_contract and the guide's written sections.
    let film = (MCPFilmSchema.contract["workflow"]?.arrayValue ?? []).compactMap(\.stringValue)
    let guide = MCPGuideTopics.all.flatMap { $0.sections.filter { !$0.name.hasPrefix("fields") }.map(\.text) }
    for text in film + guide where text.contains("quote_token") && submits(text) {
        check(text.contains("idempotency_key"), "film_contract or the guide submits with quote_token and names idempotency_key: \(text.prefix(160))")
    }
    let token = paidParameters().first { $0.path == "generate_media.quote_token" }?.text ?? ""
    check(token.contains("user asked") && token.contains("seam_review") && token.contains("idempotency_key"),
          "generate_media.quote_token is only for a shot the user asked to be made, with seam_review and idempotency_key: \(token)")
}

/// Every parameter description of the paid tools, nested ones included.
private func paidParameters() -> [(path: String, text: String)] {
    func walk(_ schema: JSONValue, _ path: String) -> [(path: String, text: String)] {
        (schema["properties"]?.objectValue ?? [:]).flatMap { name, field -> [(path: String, text: String)] in
            let here = path + "." + name
            return (field["description"]?.stringValue.map { [(here, $0)] } ?? []) + walk(field, here)
                + (field["items"].map { walk($0, here + "[]") } ?? [])
        }
    }
    return recipePaidTools.sorted { $0.rawValue < $1.rawValue }.flatMap { walk($0.definition.inputSchema, $0.rawValue) }
}

private func parameterChecks() {
    for (path, text) in paidParameters() {
        if text.range(of: #"\b(asks first|needs? approval|requires? approval)\b"#, options: .regularExpression) != nil {
            check(text.contains("ask_for_approval"), "\(path): a paid parameter that says it asks first names ask_for_approval, "
                  + "the only mode that asks about the draft: \(text)")
        }
        if text.range(of: #"\b(submit|pass)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            check(text.contains("user asked"), "\(path): a paid parameter that says to submit or pass something is only for what the user asked: \(text)")
        }
    }
    // The cards the same way: a sentence that says a paid call returns needs_confirmation says when (ask mode, "may", the 5th identical
    // request); "Beyond the draft: needs_confirmation" read as a promise in full access, where the job starts.
    for tool in recipePaidTools.sorted(by: { $0.rawValue < $1.rawValue }) {
        for sentence in recipeSentences(tool.definition.description) where sentence.contains("needs_confirmation") {
            check(sentence.range(of: #"\b([Aa]sk mode|ask_for_approval|[Mm]ay|5th)\b"#, options: .regularExpression) != nil,
                  "\(tool.rawValue)'s card says when needs_confirmation comes back: \(sentence)")
        }
    }
}

private func voiceRetryChecks(_ app: [SwiftSourceText.File]) {
    let calls = #"manage_voices action=design again|add_voiceover again|add_voiceover resume="#
    for file in app {
        for text in file.texts where text.range(of: calls, options: .regularExpression) != nil {
            if text.range(of: #"\b(asks|asked)\b"#, options: .regularExpression) != nil {
                check(text.contains("standing voice consent"), "\(file.name): a text that says a new voice call asks also says that full access "
                      + "with the standing voice consent starts at once: \(text.prefix(160))")
            }
            check(text.range(of: #"to be asked again|asks about the fee again with the current price|quotes the current price and asks"#,
                             options: .regularExpression) == nil,
                  "\(file.name): a voice step that did not happen never offers a call as the way to learn the price: \(text.prefix(160))")
        }
    }
    // Every such step comes from SkyStudioVoiceRetryWords, whose parts say the three rules.
    let words = app.first { $0.name == "SkyStudioVoiceRetryWords.swift" }?.texts.joined(separator: "\n") ?? ""
    for phrase in ["it asks them first with the current price, except in full access with the standing voice consent on record, where it ",
                   "If the user only asks what it costs now, ", "say it cannot be priced without starting it.",
                   "tell them credits_now and call nothing.", "only if they want to go ahead",
                   "tell them one_time's credits and call nothing", "the 5th identical design in a row asks even then"] {
        check(words.contains(phrase), "SkyStudioVoiceRetryWords says \"\(phrase)\"")
    }
    let callers = [("SkyStudioVoiceDesignOrder.swift", "SkyStudioVoiceRetryWords.design("),
                   ("SkyStudioVoiceOneTimeStep.swift", "SkyStudioVoiceRetryWords.enrol("),
                   ("SkyStudioVoiceFallbackFee.swift", "SkyStudioVoiceRetryWords.fallback("),
                   ("SkyStudioVoiceFallbackFee.swift", "SkyStudioVoiceRetryWords.fallbackAfterRestart("),
                   ("SkyStudioVoiceLibraryJob.swift", "SkyStudioVoiceRetryWords.enrolAfterRestart("),
                   ("SkyStudioVoiceLibraryJob.swift", "SkyStudioVoiceRetryWords.afterTopUp(")]
    for (file, call) in callers {
        check(app.contains { $0.name == file && $0.code.contains(call) }, "\(file) takes its failure step from \(call)…)")
    }
}

/// A tool that prices only when it starts (no quote_only) is never said to quote first, and a plain resume never to be free of
/// charge without the fallback fee's exception.
private func freeQuoteChecks(_ app: [SwiftSourceText.File]) {
    let promise = #"quoted again first|quotes before it spends|it quotes the current price and asks"#
    for topic in MCPGuideTopics.all {
        for section in topic.sections where section.text.range(of: promise, options: .regularExpression) != nil {
            check(false, "skycut_guide topic=\(topic.name) section=\(section.name) promises a quote before a tool that prices as it starts")
        }
    }
    for file in app {
        for text in file.texts where text.range(of: promise, options: .regularExpression) != nil {
            check(false, "\(file.name) promises a quote before a tool that prices as it starts: \(text.prefix(160))")
        }
        for text in file.texts where text.contains("resume") && text.range(of: #"never pays(?! to generate)"#, options: .regularExpression) != nil {
            check(false, "\(file.name): a resume is said never to pay: \(text.prefix(160))")
        }
    }
}

private func guidePins() {
    func section(_ tool: MCPToolName, _ name: String) -> String { MCPGuideTopics.topic(for: tool).sections.first { $0.name == name }?.text ?? "" }
    let recovery = section(.addVoiceover, "batches_recovery")
    check(!recovery.contains("It never pays") && recovery.contains("the one thing it can pay for is a fallback fee still open")
          && recovery.contains("If the user only asks what it costs, tell them one_time's credits and call nothing"),
          "add_voiceover's batches_recovery says what a plain resume can pay for and answers a price question from one_time")
    check(section(.addVoiceover, "models_languages").contains("a new paid narration of the whole script, priced as it starts"),
          "add_voiceover's models_languages says matching the models is a new paid narration, priced as it starts")
    let pitfalls = section(.listVoices, "pitfalls")
    check(pitfalls.contains("add_voiceover has no quote_only") && pitfalls.contains("paid_confirmation"),
          "list_voices' pitfalls say add_voiceover prices as it starts and point at its paid_confirmation section")
    check(section(.manageCharacters, "overview").contains("section=spending"), "manage_characters' overview points at its spending section")
    let resolution = paidParameters().first { $0.path == "generate_media.resolution" }?.text ?? ""
    check(resolution.contains("ask_for_approval") && !resolution.contains("need approval"),
          "generate_media.resolution says only ask_for_approval mode asks first: \(resolution)")
}

/// Fix round 5 (Codex CXE5): after a result that may already be charged, no new order; a result a price question can reach names no
/// paid call; a retry step does not lead to a refused call.
private func roundFiveChecks(_ app: [SwiftSourceText.File]) {
    func code(_ name: String) -> String { app.first { $0.name == name }?.code ?? "" }
    // A refused character / price change / not_found may follow an accepted, charged order: main's step, no new request.
    check(code("SkyStudioGenerationRun.swift").contains("payload[\"next_step\"] = .string(SkyStudioCharacterError.nextStep(code))\n"),
          "a refused character, price change or not_found keeps main's step, never a new film request (the order may be charged)")
    // The version already exists: this step cost nothing, and the receipt names no paid reading.
    for file in app {
        for text in file.texts where text.contains("already has its MiniMax version") {
            check(!text.contains("add_voiceover") && !text.contains("generate_missing"),
                  "\(file.name): a MiniMax-exists receipt names no paid reading: \(text.prefix(160))")
        }
    }
    // A film retry that prepares again saves the plan before quoting (a quote must match the saved render: AIFilmProduction).
    for file in app {
        for text in file.texts where text.contains("prepare_references=true") && text.contains("quote_only=true") {
            check(text.contains("save_project production") && text.contains("expected_revision"),
                  "\(file.name): a film retry that prepares again saves the production plan before quoting: \(text.prefix(160))")
        }
    }
    // upscale_clip cannot quote on its own, and its card does not promise a question.
    let upscale = MCPToolName.upscaleClip.definition.description
    check(upscale.contains("No quote_only: it cannot be priced without starting it.") && upscale.contains("May return needs_confirmation"),
          "upscale_clip's card says it cannot be priced without starting it: \(upscale)")
    // A design whose outcome was lost keeps its order: the step says not to design it again.
    let words = app.first { $0.name == "SkyStudioVoiceRetryWords.swift" }?.texts.joined(separator: "\n") ?? ""
    check(words.contains("Do not design it again (a new design is a second paid order)"), "the lost design's step forbids a second order")
    let job = code("SkyStudioVoiceLibraryJob.swift")
    check(job.components(separatedBy: "SkyStudioVoiceRetryWords.designPending(").count == 3
          && job.contains("pending: !refund && SkyStudioVoiceLibraryOrders.unresolved(error, accepted: serverID != nil)"),
          "SkyStudioVoiceLibraryJob gives a kept design order the pending step in both failure paths")
    // An unavailable voice library never sends the AI to start a narration.
    for topic in MCPGuideTopics.all {
        for section in topic.sections where section.text.contains("narrate with a preset") {
            check(false, "skycut_guide topic=\(topic.name) section=\(section.name) sends the AI to narrate as a fallback")
        }
    }
}
