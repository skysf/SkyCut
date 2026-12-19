import Foundation

// MARK: - How AI places and changes a web-motion clip
// Sources: web-motion-renderer.md (page contract and six checks), motion-presets.md section 7 (one library; which tool for
// which words, user 2026-12-05), ai-control-mcp.md (jobs, one undo step; pages never ask). No renderer or persistence
// implementation belongs here.

enum MCPGuideMotionTopic {
    static let written = MCPGuideWrittenTopics.Written(
        previousCard: nil,
        sections: [
            MCPGuideSection(name: "overview", text: """
            set_motion places a reusable web page, rendered on this Mac into a movie, on an upper video track. One \
            successful call is one undo step.

            Which tool for words on screen. Signature moments (an opening, a title card, a key emphasis, motion graphics): \
            write your own page with set_motion first; it is richer and made for this video. Ordinary text (explanations, \
            names, numbers, labels, words the user will probably edit or that must follow a canvas change): set_text with an \
            animation you design (animation_in, animation_out, their durations, animation_intensity, emphasis), not just a \
            preset. Presets and official templates are the fallback: when one fits exactly, when speed matters, or when the \
            user names SkyCut's own. get_timeline lists motion_library entries; that order is not a preference.

            Two guards for every page: declare every visible word, and its font and colour, as parameters with fields, so \
            the user can edit them without you; and look at the result at its look_times before calling it finished.

            Pages never ask for approval, in either permission mode, and need none from the user: the renderer has no \
            network or file access. No external \
            browser, download, server, paid model or network is used. A result may include job_id: wait with get_job; do not \
            submit the same page again merely because rendering is slow.
            """),
            MCPGuideSection(name: "placing", about: "page or template, parameters and fields, timing, upper tracks, changing the same clip", text: """
            Pass page with your own HTML, or template with a web entry id from get_timeline (official: is bundled; project: \
            reuses this project's page). parameters is a JSON object exposed to the page as frozen MOTION_PARAMS. \
            Pass fields to describe its editable form: key, label and type (text, font, color or number), with optional \
            minimum and maximum for numbers. Give every visible word, and its font and colour, a parameter and a field: the \
            user changes them in the inspector without you. fonts lists fixed installed font dependencies used directly by \
            the page; editable font choices belong in font-type fields and their parameter values. Font controls only offer \
            fonts available on this Mac. name labels the reusable project page.

            at is the timeline start; hit_at instead places the page's local hit second at that timeline second, so start \
            is hit_at minus hit. Never pass both. duration is the full page length (at most 60 seconds); hit must be inside \
            it and the calculated start cannot be negative. track is V2 or above, or new_video; never V1 or audio. An \
            overlap lifts the new clip to a free upper track.

            With clip_id, omitted values stay: page alone keeps the clip's parameters, fields, fonts, name and timing; \
            template keeps its parameters (over the template's defaults), name and timing and brings its own form. \
            parameters merges its top-level keys into the stored values, and the same clip id stays through the new \
            render. Nothing changes until all checks pass; failure leaves the old clip and \
            its movie intact. A deleted clip or a project edited while rendering is never overwritten by an old result.
            """),
            MCPGuideSection(name: "format", about: "hevc or prores4444: which to pick, what leaving it out does", text: """
            The movie is one of two formats, and you may pick. hevc for a page that fills every frame with an opaque \
            background: about a quarter of the size, the same look in the film. prores4444 for an opaque page when the user \
            asks for it, or when the clip will be enlarged a lot, keyed or graded hard (it keeps full colour detail).

            Leave it out when you don't mind: SkyCut decides from the rendered frames, opaque pages hevc, see-through ones \
            prores4444. A page with any see-through part is prores4444 even when hevc was asked, because hevc would turn \
            those parts black. The result says which format it became (format), its size (movie_mb) and, when that isn't what \
            you asked for, why (format_note).

            A prores4444 you asked for (not one SkyCut chose) stays with its clip: leaving format out keeps it with clip_id, \
            and a project: template brings it along (get_timeline shows it on both). auto hands the choice back to SkyCut. \
            Movies already in a project stay as they are until their clip is rendered again.
            """),
            MCPGuideSection(name: "official_templates", about: "the three bundled web designs, editable words and the collision's stable picture", text: """
            The shared library also contains three original SkyCut web templates. Use the exact official: id returned by \
            get_timeline; no page HTML is needed. Each placement stores its own page and values, so changing it cannot \
            change another placement or the bundled defaults. A successfully placed clip can also be reused through its \
            project: id.

            Box to Earth stretches a title box into a wire globe. Word Collision brings two editable words together \
            with a local flash and drifting fragments; it never shakes the whole picture. Light Through Ice opens \
            a jagged seam of light and reveals the title. All three expose text, font and color values; the collision \
            has a second editable word. Their default duration is 4 seconds, with local hits of 0.6, 0.9 and 0.5 seconds \
            respectively. Change duration or hit using the existing timing fields, and use hit_at for timeline alignment.

            Use one when it fits exactly, when speed matters or when the user names SkyCut's own; otherwise write your own \
            page. Use installed fonts. Inspect the result at its returned look_times, especially the impact and the settled \
            title; page checks establish deterministic rendering, not whether the words fit the scene.
            """),
            MCPGuideSection(name: "page_contract", about: "frame entry, parameters, page time, resources, deterministic drawing and the network lock", text: """
            Define window.motion = { frame(t), duration, ready }. frame(t) draws the picture at t seconds; it may return a \
            promise. Optional ready is a promise awaited once for fonts or image decoding; it must not wait on timers. \
            Use window.MOTION_PARAMS for parameters and window.MOTION_RENDER for the CSS viewport, output size, fps and \
            duration. The default viewport is 1080 CSS pixels high; its width follows the canvas aspect ratio. Text uses \
            this Mac's fonts. Declare those names in fonts (and font-type fields).

            Make every frame a pure function of t. Math.random and crypto are seeded for that time; page time, timers, \
            CSS animations, Web Animations and SVG animations use render time. Several page instances draw out of order; \
            never accumulate motion from the previous frame. Use installed fonts and embedded data or blob images. \
            The page receives duration and hit in MOTION_PARAMS from the record; parameter values cannot override them. \
            There are no web fonts, external files, network, workers, frames, eval, navigation, popups, media permissions or \
            lasting storage. These locks are never relaxed, including in full access mode. An unavailable lock refuses \
            the render. The page runs only in the separate locked renderer helper.
            """),
            MCPGuideSection(name: "moments", about: "a page's named moments, where they land on the timeline, look_times", text: """
            A page may name its key moments: window.motion.moments = { land: 1.5, shatter: 2.25 } (or a function returning \
            that), computed only from MOTION_PARAMS and MOTION_RENDER's size, fps and duration, never from its method. Names: \
            a lowercase letter, then up to 31 lowercase letters, digits or underscores; at most 24; seconds inside the page. \
            hit is SkyCut's own (the clip's hit counts as a moment named hit). Each moment snaps to the first frame drawn at \
            or after it. The result lists moments (name, frame, time) and moment_warnings (for example a moment where the \
            picture doesn't change); look_times includes up to three shown moments. get_timeline gives each web_motion its \
            moments with at (timeline second, while the piece shows it) and local (page second). A malformed moments value \
            fails frame_entry in your call.
            """),
            MCPGuideSection(name: "ties", about: "follow on add_clips, ties on set_motion: what follows a moment and when it doesn't", text: """
            Tie a sound, text, shape, filter or typed subtitle line to a code shot's moment and it follows that moment: when \
            the shot is rendered again, moved, trimmed, sped up or split, in the same undo step, while Linkage is on. \
            add_clips follow: "c4.land" lands the clip's hit (a sound effect's peak, or hit) on the moment, else its start, \
            and ties it (not with start, hit_at, insert or sound=separate; a picture goes on V2 or higher). set_motion clip_id=c4 ties: ["a2:land", "t1:land"] ties items where \
            they are (the offset is kept); "a2:" unties. ties goes alone, without a render. Not tieable: V1 clips, clips in \
            a link group, code shots, preset groups, and lines made from a sound (they follow their sound). Moving a tied \
            item off its moment by hand unties it; copies aren't tied. A move before 0:00 or a voice landing over another \
            voice isn't made: results list followed and not_followed (with why). get_timeline marks tied clips with follows.
            """),
            MCPGuideSection(name: "part_render", about: "range: redraw only some frames of a shot over its movie, and the refusals", text: """
            With clip_id and a changed page, template, parameters or fonts, range=[from, to] (page seconds) draws only \
            those frames; the others are kept byte for byte from the shot's movie, and two frames each side are drawn and \
            must match (else seams_differ). The length, hit, size, frame rate, format and method stay; the answer's range \
            says what was asked and drawn. Refused with one reason and nothing changed: timing_differs, method_differs, \
            receipt_unbound or movie_missing (set_motion with only its clip_id draws the shot once, then the range works), \
            movie_cleaned (restore=true first, which keeps the shot's parts), key_changed (drawn on another system), method_unavailable, clean_up_running, range_outside, \
            range_empty, range_whole, past_caps, see_through, format_differs, base_changed, moment_twice; then render the \
            whole shot. A later call without range (other than a move or a new name) draws every frame with the newest page \
            and drops the parts. Worth it for heavy shots where only part changes.
            """),
            MCPGuideSection(name: "methods", about: "pages that draw with the GPU: skycut-methods, the fallback, what a step-down says", text: """
            A page that draws with the GPU names its methods, best first: <meta name="skycut-methods" content="webgpu \
            webgl2 2d">, reads MOTION_RENDER.method and draws with it. Always write a fallback (2d at least). WebGPU: draw \
            on new OffscreenCanvas(w, h).getContext('webgpu'), await the GPU work, transferToImageBitmap(), drawImage into \
            a 2D canvas, close the bitmap; build devices and pipelines in ready; randomness only from MOTION_PARAMS, t and \
            Math.random. SkyCut picks the best method this Mac has; when it fails (a lost device, out of memory) it draws \
            the next one: the result says which was used, which wanted and why. Never name graphics methods in words \
            the user sees. get_status motion_rendering says what this Mac was measured to draw with.
            """),
            MCPGuideSection(name: "results", about: "page checks, verbatim errors, render time, look times and portable caches", text: """
            The accepted result identifies the clip and reports render_seconds, format, movie_mb, checks, and look_times: \
            inspect those timeline moments with look before calling it finished. The six checks are loads, frame_entry, same_twice, \
            no_blank_frames, no_page_errors and no_timeout. A failed page returns its own error verbatim with the check \
            results; fix that error, not the network lock. Same-time frames must match across instances, and a one- or \
            two-frame empty gap between drawn frames is refused.

            The project stores page and parameters; the movie is a cache next to it under SkyCut/Motion. Its name includes \
            the page, parameters, render settings, renderer and system fingerprint. If the cache is missing SkyCut \
            renders it again by itself, except after a clean-up the user asked for (manage_files clean_motion): then \
            get_timeline and look list motions_without_picture with why cleaned_up, exports are refused, and restore=true, \
            passed alone, renders them all again as one job without an undo step. A carried movie remains in use on another Mac until a parameter changes; different system or \
            missing fonts produce a warning because text pixels may change. Preview and export use the same movie.
            """)
        ],
        examples: [
            ["page": """
             <style>body{margin:0}</style><canvas id="c"></canvas><script>const c=document.getElementById('c'),x=c.getContext('2d');\
             c.width=MOTION_RENDER.width;c.height=MOTION_RENDER.height;window.motion={frame(t){const p=MOTION_PARAMS;\
             x.clearRect(0,0,c.width,c.height);x.globalAlpha=Math.min(1,t/0.8);x.fillStyle=p.color;x.font='120px '+p.font;\
             x.textAlign='center';x.fillText(p.title,c.width/2,c.height/2)}}</script>
             """,
             "parameters": ["title": "EXPEDITION", "font": "Didot", "color": "#F2EEE6"],
             "fields": [["key": "title", "label": "Title", "type": "text"], ["key": "font", "label": "Font", "type": "font"],
                        ["key": "color", "label": "Colour", "type": "color"]],
             "duration": 4, "hit": 0.8, "hit_at": 12.5],
            ["template": "official:box_to_earth", "parameters": ["text": "EXPEDITION"], "hit_at": 12.5],
            ["template": "project:11111111-2222-3333-4444-555555555555", "parameters": ["text": "EXPEDITION"],
             "hit_at": 58.79, "hit": 1.2, "duration": 4],
            ["clip_id": "c1", "parameters": ["text": "TO THE POLE"]]
        ],
        related: ["set_text", "get_timeline", "get_job", "look", "rules"],
        readingTip: "For a stored template or a parameter change, read only section=placing; for a new page, also read section=page_contract; moments, ties, part_render and methods when you use them."
    )
}
