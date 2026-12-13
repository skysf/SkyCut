import Foundation

// MARK: - The web-motion editing tool's card and parameters
// Stores no page and runs no code here. Native presets stay on set_text; this tool edits a rendered movie clip.
// Which tool for which words (user, 2026-12-05): signature moments get the AI's own page first, ordinary text set_text
// with its own animation, presets and templates are the fallback (motion-presets.md section 7). Pages never ask.
// The page contract and recovery are in MCPGuideMotionTopic (web-motion-renderer.md / ai-control-mcp.md).

enum MCPMotionTool {
    static var definition: MCPToolDefinition {
        MCPToolDefinition(
            .setMotion, title: "Web motion",
            description: """
            Write your own web page for signature moments (opening, title card, key emphasis, motion graphics), placed on an \
            upper video track; clip_id updates it. Ordinary text: set_text with your own animation. Presets and templates are \
            the fallback. Put visible words in fields. Never asks; network stays locked. One undo step. Returns a result or \
            job_id; wait with get_job. Read skycut_guide topic=set_motion.
            """,
            input: MCPSchema.object([
                "template": MCPSchema.string("Web template id from get_timeline's motion library."),
                "page": MCPSchema.string("Your page's HTML (first choice for signature moments); window.motion.frame(t) draws each frame."),
                "parameters": MCPSchema.object([:], description: "Page values; passed keys merge with the stored values."),
                "fields": MCPSchema.array(of: MCPSchema.object([
                    "key": MCPSchema.string("Parameter key."),
                    "label": MCPSchema.string("Form label."),
                    "type": MCPSchema.string("Form control.", oneOf: ["text", "font", "color", "number"]),
                    "minimum": MCPSchema.number("Number's minimum."),
                    "maximum": MCPSchema.number("Number's maximum.")
                ], required: ["key", "label", "type"]), "Form for every visible word, font and colour, so the user can edit them."),
                "clip_id": MCPSchema.string("Re-render this web-motion clip instead of adding one."),
                "at": MCPSchema.number("Timeline start, seconds (≥ 0); exclusive with hit_at.", minimum: 0),
                "hit_at": MCPSchema.number("Timeline second (≥ 0) the page's hit lands on; exclusive with at.", minimum: 0),
                "hit": MCPSchema.number("Page-relative hit, seconds (0–60, inside duration).", minimum: 0, maximum: 60),
                "duration": MCPSchema.number("Page length, seconds (> 0, at most 60).", minimum: 0, maximum: 60),
                "track": MCPSchema.string("Upper video track V2+ or new_video; default first free upper track."),
                "name": MCPSchema.string("Name for this project's reusable page."),
                "fonts": MCPSchema.array(of: MCPSchema.string("Installed font name."), "Fonts the page uses; recorded for portability warnings."),
                "format": MCPSchema.string(
                    "hevc: opaque, a quarter the size. prores4444: enlarged a lot, keyed, graded hard. Left out: SkyCut decides or as it was.",
                    oneOf: ["auto", "hevc", "prores4444"]),
                "restore": MCPSchema.boolean("true, alone: render the project's cleaned-up motions again (a job); when the user asks or before an export.")
            ])
        )
    }
}
