import Foundation
import SrtFlowShared

// Pure checks of the shared module SrtFlowShared (docs/plans/2026-12-17-edit-receipt.md): `swift run SrtFlowSharedChecks`.
// Exit code 0 and "All … checks passed." when every check holds. Each area has its own file; this one only has the helpers
// and the order (keep assertions out of the top level: Swift's type checker slows down badly on a long top-level script).

private var failures = 0
private var checks = 0

func check(_ condition: Bool, _ message: @autoclosure () -> String, file: String = #fileID, line: Int = #line) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL [\(file):\(line)] \(message())")
    }
}

func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: @autoclosure () -> String,
                              file: String = #fileID, line: Int = #line) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL [\(file):\(line)] \(message()): got \(actual), expected \(expected)")
    }
}

/// Close enough for seconds computed two ways.
func checkClose(_ actual: Double?, _ expected: Double, _ message: @autoclosure () -> String, within: Double = 1e-6,
                file: String = #fileID, line: Int = #line) {
    checks += 1
    guard let actual, abs(actual - expected) <= within else {
        failures += 1
        print("FAIL [\(file):\(line)] \(message()): got \(actual.map { "\($0)" } ?? "nil"), expected \(expected)")
        return
    }
}

runToleranceChecks()
runRunChecks()
runPairChecks()
runWordChecks()
runCutChecks()
runReceiptChecks()
runMoveChecks()
runHandsOffChecks()
runFixChecks()
runKindChecks()
runRowChecks()
runMomentChecks()
runReceiptMomentChecks()
runReceiptMomentProofChecks()
runReceiptMomentLineageChecks()
runReceiptMomentRoundsChecks()
runReceiptMomentRunChecks()
runGoldenReceiptChecks()
runRecipeChecks()
runPerformanceChecks()

if failures == 0 {
    print("All \(checks) checks passed.")
} else {
    print("\(failures) of \(checks) checks FAILED.")
    exit(1)
}
