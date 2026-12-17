import Foundation
import SrtFlowShared

// SeamRule: each pipeline's own 10 ms rule (docs/plans/2026-12-17-edit-receipt.md section 4.5). The export starts a gap only
// past the tolerance (`>`), the audio engine joins only below it (`<`), so exactly 10 ms is a seam for one and a gap for the other.

func runToleranceChecks() {
    let export = SeamRule(tolerance: 0.01, inclusive: true)
    let engine = SeamRule(tolerance: 0.01, inclusive: false)
    check(export.isSeam(gap: 0.01), "the export plays a gap of exactly 10 ms as a seam (it starts a gap only past it)")
    check(!engine.isSeam(gap: 0.01), "the audio engine leaves a gap of exactly 10 ms (it joins only below it)")
    check(export.isSeam(gap: 0.009) && engine.isSeam(gap: 0.009), "below 10 ms both join")
    check(!export.isSeam(gap: 0.011) && !engine.isSeam(gap: 0.011), "past 10 ms both leave a gap")
    check(SeamRule.touching.isSeam(gap: 0) && SeamRule.touching.isSeam(gap: 1e-9), "touching pieces make a seam")
    check(SeamRule.touching.isSeam(gap: -0.5), "overlapping pieces (a transition) make a seam")
    check(!SeamRule.touching.isSeam(gap: 0.001), "a track without a seam tolerance leaves even 1 ms as a gap")

    let tolerances = EditTolerances(epsilon: 0.0005, replacementSlack: 0.05)
    checkEqual(tolerances.clickLineDB, -45, "the click line defaults to -45 dBFS")
    checkEqual(tolerances.clickWindow, 0.005, "the click hint reads 5 ms next to an edge")
    checkEqual(tolerances.maxSpots, 12, "a receipt lists at most 12 spots")
    checkEqual(tolerances.spotPadding, 1, "a spot runs 1 s before and after")
}
