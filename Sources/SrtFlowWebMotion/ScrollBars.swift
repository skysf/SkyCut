import AppKit

// MARK: - One kind of scroll bars for every page: the overlay kind, which no frame shows
//
// Owns: which kind of scroll bars WebKit gives this process's pages. Does not own: what a page scrolls.
//
// Why a pin: macOS has two kinds, chosen in System Settings ("Show scroll bars") or, by default, from the pointing device. With a
// trackpad they lie over the content and take no room. With a mouse, with "Always", and on GitHub's virtual Macs (nothing chosen there;
// AppKit says overlay when a process starts and legacy within 3 s) they are the legacy kind: as soon as a page is a few pixels taller
// or wider than its frame (an inline canvas and its baseline gap of 4 px are enough), a bar takes 17 px off the page's width, the page
// is laid out narrower, and the bar is part of the picture. The same page then drew another movie there: scroll bars in it, its ground no
// longer reaching the edges, so an opaque page read as see-through and became ProRes 4444
// (2026-12-19, docs/bugfixes/2026-12-19-web-motion-scroll-bars-in-movies.md).
// Now every Mac draws a page as one with a trackpad does, whose frames stay what they were. A page drawn on a Mac with legacy bars may
// differ when it is drawn again, without the bar, also one that showed them on purpose. docs/architecture/web-motion-renderer.md, section 10.

enum ScrollBars {
    /// Call before the first web view: WebKit asks NSScroller for the kind when it starts a page's process. Only this process is told,
    /// through its argument domain, which outranks the person's setting here and is never written anywhere.
    @MainActor static func pinToOverlay() {
        let domain = UserDefaults.argumentDomain, defaults = UserDefaults.standard
        var arguments = defaults.volatileDomain(forName: domain)
        arguments["AppleShowScrollBars"] = "WhenScrolling"
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(arguments, forName: domain)
    }
}
