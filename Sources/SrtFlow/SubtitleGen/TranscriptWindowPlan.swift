import Foundation
import SrtFlowCore

// MARK: - Which windows of one file the harvester recognizes (TranscriptHarvester, plan section 5.1 of the edit receipt)
//
// What it covers: from the ranges asked for and the ranges already covered, the gaps (padded half a second each side, kept
// inside the file) cut into windows of at most two minutes. Ordinary runs count this Mac's transcript cache as covered; a
// trusted run (the edit receipt's own job) counts nothing as covered, so every range asked for is recognized again: the
// cache is keyed by path, size and length and can't prove it is of this very file.
// What it doesn't: reading, recognizing or saving (TranscriptHarvester).

enum TranscriptWindowPlan {
    /// The windows to recognize for `desired` (the file's own seconds), given what `cached` covers.
    static func windows(desired: [SourceRange], cached: [SourceRange], trusted: Bool, assetEnd: Double,
                        maxDuration: Double) -> [SourceRange] {
        let gaps = TranscriptLedger.padded(
            TranscriptLedger.gaps(desired: desired, covered: trusted ? [] : cached),
            padding: 0.5,
            within: SourceRange(start: 0, end: assetEnd)
        )
        return TranscriptLedger.windows(gaps, maxDuration: maxDuration)
    }
}
