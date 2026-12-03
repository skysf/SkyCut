import Foundation

/// The identity the check or render script gave this run: `<base>.run<pid>` (test_app_run_id in scripts/test-app-cleanup.sh).
/// A new one per run, so two runs of one check at once never share data folders, preferences or window state
/// (docs/bugfixes/2026-12-03-test-apps-used-the-users-data.md). Stops when the binary was started any other way: it would not
/// be kept apart from the user's apps or from another run.
func isolatedRunDomain(_ base: String) -> String {
    let domain = Bundle.main.bundleIdentifier ?? ""
    let run = domain.hasPrefix(base + ".run") ? domain.dropFirst(base.count + 4) : ""
    guard !run.isEmpty, run.allSatisfy({ ("0"..."9").contains($0) }) else {
        fatalError("Start this through its script: it needs the bundle id \(base).run<pid>, not '\(domain)'")
    }
    return domain
}
