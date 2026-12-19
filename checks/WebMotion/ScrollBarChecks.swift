import Foundation
import SrtFlowWebMotionKit

// Scroll bars (docs/architecture/web-motion-renderer.md, section 10; docs/bugfixes/2026-12-19-web-motion-scroll-bars-in-movies.md).
// A Mac with a mouse, one set to "Show scroll bars: Always" and GitHub's virtual Macs give web pages the kind that takes room and is
// part of the picture; the helper pins its pages to the kind no frame shows. Each page here is taller than its
// frame. It must draw exactly what the same page draws with its bars switched off in its own CSS, as this Mac is set and as one set to
// "Always" (that helper is started with the setting in its argument domain: nobody's preferences are touched).

enum ScrollBarChecks {
    static func run() async {
        section("Scroll bars")
        let always = Fixture.folder.appendingPathComponent("always-shows-bars.sh")
        do {
            try FileManager.default.createDirectory(at: Fixture.folder, withIntermediateDirectories: true)
            try "#!/bin/sh\nexec \"\(Fixture.helper)\" -AppleShowScrollBars Always\n".write(to: always, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: always.path)
        } catch { return check(false, "the helper of a Mac that always shows scroll bars could not be prepared: \(error)") }
        for (name, body) in [("taller", inlineCanvas), ("scrolls", scrollsItsWindow)] {
            guard let hidden = await render(Fixture.job(page(body, barsHidden: true), name: "bars-\(name)-hidden")).render else {
                check(false, "the page without scroll bars renders (\(name))")
                continue
            }
            for (what, helper) in [("as this Mac is set", Fixture.helper), ("on a Mac that always shows them", always.path)] {
                Fixture.setEnvironment("SRTFLOW_WEB_MOTION_HELPER", helper)
                let outcome = await render(Fixture.job(page(body, barsHidden: false), name: "bars-\(name)"))
                Fixture.setEnvironment("SRTFLOW_WEB_MOTION_HELPER", Fixture.helper)
                let drawn = outcome.render?.result
                let differ = zip(drawn?.frameHashes ?? [], hidden.result.frameHashes).filter { $0 != $1 }.count
                check(drawn?.frameHashes == hidden.result.frameHashes && drawn?.seeThroughFrames == [] && drawn?.movie?.format == .hevc,
                      "a page \(name == "taller" ? "a few pixels taller than its frame" : "that scrolls its window") shows no scroll bars \(what): "
                        + "the frames it has without them, opaque (\(drawn == nil ? outcome.summary : "\(differ) differ, \(drawn?.seeThroughFrames?.count ?? 0) see-through, \(drawn?.movie?.format.rawValue ?? "?")"))")
            }
        }
    }

    private static func page(_ body: String, barsHidden: Bool) -> String {
        "<!doctype html><html><head><style>html,body{margin:0;background:transparent}\(barsHidden ? "::-webkit-scrollbar{display:none}" : "")</style></head><body>\(body)</body></html>"
    }

    /// The canvas is the whole ground and, as an inline element, sits on a baseline: the page is a few pixels taller than its frame.
    private static let inlineCanvas = """
        <canvas id="c"></canvas><script>
        const c = document.getElementById('c'), W = MOTION_RENDER.pixelWidth, H = MOTION_RENDER.pixelHeight;
        c.width = W; c.height = H; c.style.width = '100%'; c.style.height = '100%';
        const ctx = c.getContext('2d');
        window.motion = { frame(t) {
          ctx.fillStyle = '#204060'; ctx.fillRect(0, 0, W, H);
          ctx.fillStyle = '#e0e0e0'; ctx.fillRect(10 + t * 40, 40, 30, 30);
        } };
        </script>
        """

    private static let scrollsItsWindow = """
        <div style="height:900px;background:linear-gradient(#204060,#602040);color:#fff;font:30px Helvetica">SCROLL</div><script>
        window.motion = { frame(t) { window.scrollTo(0, t * 300); } };
        </script>
        """
}
