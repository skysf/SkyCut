import Foundation
import SrtFlowWebMotionKit

// The backing scale (docs/architecture/web-motion-renderer.md, section 10). WebKit gives each windowless view the scale of
// the display with the keyboard focus: on a Mac with a Retina panel and a 1x display one render's views got 2 and 1, and
// every page was refused (docs/bugfixes/2026-12-05-web-motion-mixed-display-scales.md). CI has one display, so
// `SRTFLOW_WEB_MOTION_TEST_SCALES` makes the helper give its views such scales, in creation order (the calibration page
// first, the last value repeating). Whatever they are, the page must be accepted with the same frames as on a 1x display:
// the page's 13 px caption is what WebKit draws bigger at scale 2 (its 9 pt minimum font size after a 0.5 zoom).
// A scale the helper cannot give must refuse the render: otherwise, on CI's one display, a WebKit without the override
// would pass every case without simulating anything (`SRTFLOW_WEB_MOTION_TEST_BREAK_SCALE_OVERRIDE` acts as one).

enum ScaleChecks {
    static let variable = "SRTFLOW_WEB_MOTION_TEST_SCALES"
    static let breakOverride = "SRTFLOW_WEB_MOTION_TEST_BREAK_SCALE_OVERRIDE"
    /// The scale the helper pins every page instance to (`BackingScale.pinned`; this check does not link the helper).
    static let pinned = 1.0

    static func run() async {
        section("Backing scale")
        Fixture.setEnvironment(breakOverride, "1")
        let ungiven = await rendered(scales: "2")
        Fixture.setEnvironment(breakOverride, nil)
        if case .failed(.rendererFailed(let message)) = ungiven {
            check(message.contains("asked for backing scale 2.0, but WebKit's device-scale override is missing"),
                  "a scale the helper cannot give (no override) refuses the render instead of passing unsimulated: \(message)")
        } else {
            check(false, "a scale the helper cannot give (no override) refuses the render instead of passing unsimulated "
                + "(\(ungiven.summary))")
        }
        let reference = await rendered(scales: "1")
        guard let base = reference.render else {
            check(false, "the scale page is accepted on a 1x display (\(reference.summary))")
            return
        }
        check(base.result.alpha?.deviceScale == pinned,
              "on a 1x display the page draws at backing scale 1 (\(String(describing: base.result.alpha?.deviceScale)))")
        let cases = [
            ("", "this Mac's own displays"),
            ("2", "a Retina display"),
            ("2,1", "the calibration page at 2 and the page instances at 1 (a Retina panel and a 1x display)"),
            ("1,2", "the calibration page at 1 and the page instances at 2"),
            ("1,2,1,2", "page instances at different scales"),
        ]
        for (scales, what) in cases {
            let outcome = await rendered(scales: scales)
            guard let done = outcome.render else {
                check(false, "views given \(what) render the page instead of refusing it (\(outcome.summary))")
                continue
            }
            let scale = done.result.alpha?.deviceScale
            check(scale == pinned && done.result.frameHashes == base.result.frameHashes,
                  "views given \(what) draw the page at backing scale 1 with the same \(base.result.frameHashes.count) frames "
                  + "as on a 1x display (scale \(String(describing: scale)), "
                  + "\(zip(done.result.frameHashes, base.result.frameHashes).filter { $0 != $1 }.count) frames differ)")
        }
    }

    private static func rendered(scales: String) async -> RenderOutcome {
        Fixture.setEnvironment(variable, scales.isEmpty ? nil : scales)
        defer { Fixture.setEnvironment(variable, nil) }
        let name = scales.isEmpty ? "own" : scales.replacingOccurrences(of: ",", with: "-")
        return await render(Fixture.job(page, name: "scale-\(name)"))
    }

    /// A 13 px caption, a 30 px title with a shadow and an SVG stroke, moving with t (every frame drawn).
    static let page = """
        <!doctype html><html><head><meta charset="utf-8"><style>
        html,body{margin:0;background:transparent;overflow:hidden}
        #caption{position:absolute;left:12px;top:12px;font:13px Helvetica;color:#fff;white-space:nowrap}
        #title{position:absolute;left:12px;top:40px;font:600 30px Helvetica;color:#ffd24a;text-shadow:0 2px 5px rgba(0,0,0,.7)}
        </style></head><body><div id="caption">A caption set in 13 px type</div><div id="title">SCALE</div>
        <svg width="320" height="180" style="position:absolute;left:0;top:0">
        <path id="arc" d="M10 170 C 80 60, 160 60, 300 160" stroke="#00ff88" stroke-width="3.3" fill="none"/></svg>
        <script>
        window.motion = { duration: 1, frame(t) {
          document.getElementById('title').style.transform = 'translateX(' + (t * 100).toFixed(2) + 'px)';
          document.getElementById('arc').setAttribute('stroke-dasharray', (40 + 300 * t).toFixed(1) + ' 1000');
        } };
        </script></body></html>
        """
}
