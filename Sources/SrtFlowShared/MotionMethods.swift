import Foundation

// MARK: - How a code shot draws: the methods a page names, and which one an attempt uses
//
// What it covers (docs/plans/2026-12-18-code-shots.md, section 8.3): the page's `<meta name="skycut-methods"
// content="webgpu webgl2 2d">` (best first; without it nothing changes), and the choice for one attempt: the first method the
// page names that this Mac can use and that hasn't failed in this render. The App sends the chosen one, the page reads it as
// `MOTION_RENDER.method`, and the helper checks it against the same tag.
// What it doesn't: what this Mac can use (measured by the helper's calibration run, cached by the App), the attempts
// themselves (the App), the secure origin a `webgpu` attempt loads at (the helper's lock). The person never sees these
// names (section 8.4).

/// One way a page draws. `canvas2d` is the browser's plain 2D engine, which every Mac has.
public enum MotionMethod: String, Codable, CaseIterable, Sendable {
    case webgpu
    case webgl2
    case canvas2d = "2d"
}

public enum MotionMethods {
    public static let metaName = "skycut-methods"

    public enum Declaration: Equatable, Sendable {
        /// No tag: the page draws as it always did; no method is sent.
        case none
        /// Best first, each once.
        case methods([MotionMethod])
        case malformed(String)
    }

    /// The methods named by the page's `skycut-methods` meta tag. Comments, scripts and styles are skipped (a tag there is
    /// not a tag the browser reads); a second tag, an unknown or repeated name, or an empty list is malformed.
    public static func declared(in html: String) -> Declaration {
        let contents = MetaTags.contents(named: metaName, in: html)
        guard let content = contents.first else { return .none }
        guard contents.count == 1 else { return .malformed("The page has \(contents.count) skycut-methods meta tags; keep one.") }
        var methods: [MotionMethod] = []
        for word in content.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }) {
            guard let method = MotionMethod(rawValue: String(word).lowercased()) else {
                return .malformed("The skycut-methods meta tag names '\(word.prefix(40))'; use webgpu, webgl2 and 2d, best first.")
            }
            guard !methods.contains(method) else {
                return .malformed("The skycut-methods meta tag names \(method.rawValue) twice.")
            }
            methods.append(method)
        }
        guard !methods.isEmpty else { return .malformed("The skycut-methods meta tag names no method.") }
        return .methods(methods)
    }

    /// The method for the next attempt: the first one the page names that this Mac can use (`available`; 2d always) and
    /// that hasn't failed in this render. nil: none is left (the page can't be drawn here).
    public static func choose(_ methods: [MotionMethod], available: Set<MotionMethod>, failed: Set<MotionMethod> = []) -> MotionMethod? {
        methods.first { ($0 == .canvas2d || available.contains($0)) && !failed.contains($0) }
    }
}

/// Finding one meta tag's content in a page, the way a browser would see the tag (pure text scanning; no DOM here).
enum MetaTags {
    /// The `content` of every `<meta name="…">` with this name, in page order.
    static func contents(named wanted: String, in html: String) -> [String] {
        let text = Array(html.utf8)
        var found: [String] = []
        var index = 0
        while index < text.count {
            guard text[index] == UInt8(ascii: "<") else { index += 1; continue }
            if starts(text, at: index, with: "<!--") {
                index = end(of: "-->", in: text, from: index + 4)
            } else if let raw = rawTextElement(text, at: index) {
                index = end(of: "</\(raw)", in: text, from: index + raw.utf8.count + 1)
            } else if starts(text, at: index, with: "<meta"), index + 5 < text.count, isTagBreak(text[index + 5]) {
                let (attributes, next) = parseAttributes(text, from: index + 5)
                if attributes["name"]?.lowercased() == wanted.lowercased(), let content = attributes["content"] { found.append(content) }
                index = next
            } else {
                index += 1
            }
        }
        return found
    }

    /// `script` or `style` when a tag of that name starts here: its text is not markup.
    private static func rawTextElement(_ text: [UInt8], at index: Int) -> String? {
        for name in ["script", "style"] where starts(text, at: index, with: "<" + name) {
            let after = index + name.utf8.count + 1
            if after < text.count, isTagBreak(text[after]) { return name }
        }
        return nil
    }

    private static func isTagBreak(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: ">") || byte == UInt8(ascii: "/") || byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C
    }

    /// Case-insensitive ASCII prefix test.
    private static func starts(_ text: [UInt8], at index: Int, with prefix: String) -> Bool {
        let bytes = Array(prefix.utf8)
        guard index + bytes.count <= text.count else { return false }
        for (offset, byte) in bytes.enumerated() where lower(text[index + offset]) != byte { return false }
        return true
    }

    private static func lower(_ byte: UInt8) -> UInt8 { (65...90).contains(byte) ? byte + 32 : byte }

    /// The index just past `marker` (case-insensitive), or the end of the text.
    private static func end(of marker: String, in text: [UInt8], from start: Int) -> Int {
        var index = start
        while index < text.count {
            if starts(text, at: index, with: marker) { return index + marker.utf8.count }
            index += 1
        }
        return text.count
    }

    /// Attributes up to the tag's `>` (names lowercased; values unquoted), and the index after it.
    private static func parseAttributes(_ text: [UInt8], from start: Int) -> ([String: String], Int) {
        var attributes: [String: String] = [:]
        var index = start
        func skipSpace() { while index < text.count, text[index] == 0x20 || (0x09...0x0D).contains(text[index]) { index += 1 } }
        while index < text.count {
            skipSpace()
            guard index < text.count, text[index] != UInt8(ascii: ">") else { break }
            if text[index] == UInt8(ascii: "/") { index += 1; continue }
            let nameStart = index
            while index < text.count, !isTagBreak(text[index]), text[index] != UInt8(ascii: "=") { index += 1 }
            let name = String(decoding: text[nameStart..<index].map(lower), as: UTF8.self)
            skipSpace()
            var value = ""
            if index < text.count, text[index] == UInt8(ascii: "=") {
                index += 1
                skipSpace()
                if index < text.count, text[index] == UInt8(ascii: "\"") || text[index] == UInt8(ascii: "'") {
                    let quote = text[index]
                    let valueStart = index + 1
                    index = valueStart
                    while index < text.count, text[index] != quote { index += 1 }
                    value = String(decoding: text[valueStart..<min(index, text.count)], as: UTF8.self)
                    index = min(index + 1, text.count)
                } else {
                    let valueStart = index
                    while index < text.count, !isTagBreak(text[index]) || text[index] == UInt8(ascii: "/") { index += 1 }
                    value = String(decoding: text[valueStart..<index], as: UTF8.self)
                }
            }
            if !name.isEmpty, attributes[name] == nil { attributes[name] = value }
        }
        return (attributes, min(index + 1, text.count))
    }
}
