import Foundation
import SrtFlowWebMotionKit

// A code shot's moments, read at load (docs/plans/2026-12-18-code-shots.md, section 5): an object or a function of the
// parameters, snapped to the first frame at or after each, the same in every page instance and in two renders; `hit` and
// a malformed declaration fail "frame entry" in a render asked for in the call and read as none (with a warning) in
// recovery; instances that disagree fail "same t twice" with both values; a moment where the picture doesn't change is
// a warning, not a failure.

enum MomentChecks {
    static func run() async {
        section("Moments at load")
        await readAndSnapped()
        await refusedWhenAsked()
        await disagreeing()
        await stillPicture()
    }

    /// 1 s at 12 fps: a moving box, and the moments given.
    static func page(_ moments: String) -> String {
        """
        <!doctype html><html><body style="margin:0;background:transparent"><div id="b" style="position:absolute;top:40px;width:40px;\
        height:40px;background:#fc0"></div><script>
        window.motion = { moments: \(moments), frame(t) { document.getElementById('b').style.left = (10 + t * 200) + 'px'; } };
        </script></body></html>
        """
    }

    private static func job(_ moments: String, name: String, strict: Bool = true, parameters: [String: Any] = [:]) -> WebMotionJob {
        var job = Fixture.job(page(moments), name: name, parameters: parameters, limits: Fixture.tight)
        job.strictMoments = strict
        return job
    }

    private static func readAndSnapped() async {
        let object = await render(job("{ land: 0.5, rise: 0.26 }", name: "moments-object"))
        let expected = [WebMotionMoment(name: "rise", frame: 4, time: 4.0 / 12), WebMotionMoment(name: "land", frame: 6, time: 0.5)]
        check(object.render?.result.moments == expected,
              "moments are read and snapped to the first frame at or after them, in frame order: \(String(describing: object.render?.result.moments))")
        let again = await render(job("{ land: 0.5, rise: 0.26 }", name: "moments-object-again"))
        check(again.render?.result.moments == expected && again.render?.result.frameHashes == object.render?.result.frameHashes,
              "two renders give the same moments")
        let function = await render(job("function () { return { peak: MOTION_PARAMS.peak, start: 0 }; }", name: "moments-function",
                                        parameters: ["peak": 0.75]))
        check(function.render?.result.moments == [WebMotionMoment(name: "start", frame: 0, time: 0), WebMotionMoment(name: "peak", frame: 9, time: 0.75)],
              "a function of the parameters gives them too: \(String(describing: function.render?.result.moments))")
        let none = await render(job("undefined", name: "moments-none"))
        check(none.render?.result.moments == [] && none.render?.result.momentWarnings == nil,
              "a page without moments declares none (an empty list, never unknown)")
    }

    private static func refusedWhenAsked() async {
        let cases: [(String, String, String)] = [
            ("{ hit: 0.5 }", "hit", "may not name 'hit'"), ("'soon'", "string", "must be an object"),
            ("{ late: 2 }", "late", "outside the render"), ("{ huge: Number.MAX_VALUE }", "huge", "outside the render"),
            ("{ Land: 0.5 }", "name", "is not allowed"),
            ("function () { return Promise.resolve({ land: 0.5 }); }", "promise", "not a promise"),
            ("function () { throw new Error('nope'); }", "throws", "could not be read"),
        ]
        for (moments, name, says) in cases {
            let asked = await render(job(moments, name: "moments-\(name)"))
            check(asked.rejected?.failure?.check == .frameEntry && asked.rejected?.failure?.message.contains(says) == true,
                  "\(name): a render asked for in the call fails \"frame entry\" saying \(says): \(asked.rejected?.failure?.message ?? asked.summary)")
            let recovery = await render(job(moments, name: "moments-\(name)-recovery", strict: false))
            check(recovery.render?.result.moments == [] && recovery.render?.result.momentWarnings?.first?.contains(says) == true,
                  "\(name): recovery reads it as none, with a warning: \(recovery.render?.result.momentWarnings ?? [recovery.summary])")
        }
    }

    private static func disagreeing() async {
        // performance.timeOrigin is each page instance's own: the moment differs between instances.
        let run = await render(job("{ land: 0.5 + (performance.timeOrigin % 1000) * 1e-9 }", name: "moments-disagree"))
        let message = run.rejected?.failure?.message ?? ""
        check(run.rejected?.failure?.check == .sameTwice && message.contains("'land' is at 0.5") && message.contains("on another"),
              "page instances that disagree fail \"same t twice\" with both values: \(message.isEmpty ? run.summary : message)")
    }

    private static func stillPicture() async {
        // The box stops at 0.5 s: 'stopped' (frame 8) looks like frame 7; 'moving' (frame 3) doesn't; frame 0 has nothing before it.
        let html = """
            <!doctype html><html><body style="margin:0;background:transparent"><div id="b" style="position:absolute;top:40px;width:40px;\
            height:40px;background:#fc0"></div><script>
            window.motion = { moments: { begin: 0, moving: 0.25, stopped: 0.66 },
              frame(t) { document.getElementById('b').style.left = (10 + Math.min(t, 0.5) * 200) + 'px'; } };
            </script></body></html>
            """
        var stillJob = Fixture.job(html, name: "moments-still", limits: Fixture.tight)
        stillJob.strictMoments = true
        let run = await render(stillJob)
        let warnings = run.render?.result.momentWarnings ?? []
        check(run.render != nil && warnings.count == 1 && warnings.first?.contains("'stopped'") == true,
              "a moment where the picture doesn't change is a warning, not a failure, and only that one: \(warnings) \(run.summary)")
    }
}
