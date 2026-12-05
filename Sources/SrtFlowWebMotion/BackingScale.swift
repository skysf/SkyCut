import Foundation
import WebKit

// MARK: - One backing scale for every page instance
//
// Owns: the backing scale every windowless page view draws at, and the test seam that stands in for a Mac whose displays
// have different scales. Does not own: sizing a view from the scale (`HelperRun`, `PageWorker`) or checking the ratio a
// page reports (`HelperRun.validate`).
//
// Why a pin: WebKit gives a windowless WKWebView the scale of `NSScreen.main` when the view is made, and in a process
// without windows that is the display with the keyboard focus. On a Mac with a Retina panel and a 1x display one render's
// views got different scales (measured 2026-12-05: the first view 2, every later one 1), and every page was refused. The
// zoom is pixel ratio ÷ scale, and the zoom changes pixels: WebKit's minimum logical font size (9 pt after zoom) drew
// 15.5 px text at 18 px at zoom 0.5, and SVG and shadow edges moved. Frames from a scale-1 and a scale-2 view differ, so
// sizing each view for the scale it got cannot keep "same t twice" or "two renders identical". Every view is pinned to
// scale 1 before it loads, on every Mac and display. docs/architecture/web-motion-renderer.md, section 10.

@MainActor
enum BackingScale {
    /// The scale every page instance draws at: one device pixel per point, so a view's points are the output's pixels.
    static let pinned = 1.0

    /// Key-value coding reaches WebKit's non-public `-_setOverrideDeviceScaleFactor:` / `-_overrideDeviceScaleFactor`.
    private static let key = "overrideDeviceScaleFactor"
    private static let accessors = ["_setOverrideDeviceScaleFactor:", "_overrideDeviceScaleFactor"].map(NSSelectorFromString)

    /// Pins `web` to `pinned`; call before it loads anything. False when this WebKit has no override or it does not read
    /// back: the render then runs at the scale WebKit gave the view (measured on the calibration page), and a page instance
    /// at another scale refuses the render with that reason.
    @discardableResult
    static func pin(_ web: WKWebView) -> Bool {
        set(pinned, on: web)
    }

    /// Test seam, `SRTFLOW_WEB_MOTION_TEST_SCALES=2,1`: the scale each new view is given before `pin`, in creation order
    /// (the calibration page first; the last value repeats), as WebKit does on a Mac with mixed displays. Unset: nothing.
    /// A scale that does not read back fails the render: nothing was simulated, so a check passing anyway proves nothing.
    static func simulateDisplay(_ web: WKWebView) throws {
        guard !simulated.isEmpty else { return }
        let scale = simulated[min(viewsMade, simulated.count - 1)]
        viewsMade += 1
        guard set(scale, on: web) else {
            throw HelperFailure(description: "SRTFLOW_WEB_MOTION_TEST_SCALES asked for backing scale \(scale), but WebKit's "
                + "device-scale override is missing or did not read it back: this run cannot stand in for that display.")
        }
    }

    private static var viewsMade = 0
    private static let simulated: [Double] = (ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_TEST_SCALES"] ?? "")
        .split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }.filter { $0 > 0 }
    /// Test seam, `SRTFLOW_WEB_MOTION_TEST_BREAK_SCALE_OVERRIDE=1`: act as a WebKit without the override.
    private static let overrideBroken = ProcessInfo.processInfo.environment["SRTFLOW_WEB_MOTION_TEST_BREAK_SCALE_OVERRIDE"] == "1"

    private static func set(_ scale: Double, on web: WKWebView) -> Bool {
        guard !overrideBroken, accessors.allSatisfy({ web.responds(to: $0) }) else { return false } // KVC would throw
        web.setValue(scale, forKey: key)
        return (web.value(forKey: key) as? NSNumber)?.doubleValue == scale
    }
}
