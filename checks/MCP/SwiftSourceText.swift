import Foundation

// A Swift source file read the way the compiler reads its comments and string literals, for the checks that look for what the App
// tells the AI (the App's own sources are not compiled into this binary, so they are read as text). Comments are dropped, so a
// sentence moved into a comment no longer counts (MCP-41 fix round 4, Codex CXE4 note 1); string literals are kept, and literals
// joined with + read as one text (an expression), as the AI reads them.
// Covers //, nested /* */, "…", """…""", raw #"…"# strings, escapes and \(…) interpolations (kept as written inside their literal).
// Not covered: bare /regex/ literals (the App has none; a quote inside one would be read as a string).

enum SwiftSourceText {
    private enum Piece {
        case code(String)
        /// `source`: the literal as written, quotes included; `text`: what is between its quotes.
        case literal(source: String, text: String)
    }

    /// One App source read once: its file name, its code without comments and its string expressions.
    struct File {
        let name: String
        let code: String
        let texts: [String]
    }

    /// The App's Swift sources (Sources/SrtFlow), read once for every check that looks at them.
    static let app: [File] = files().map { file in
        let read = pieces(file.source)
        return File(name: file.name, code: code(read), texts: expressions(read))
    }

    /// The source without its comments (string literals as written).
    static func code(_ source: String) -> String { code(pieces(source)) }

    /// The text of each string expression: one literal, or literals joined with +, outside comments.
    static func expressions(_ source: String) -> [String] { expressions(pieces(source)) }

    private static func code(_ pieces: [Piece]) -> String {
        pieces.map { piece in
            switch piece {
            case .code(let text): return text
            case .literal(let source, _): return source
            }
        }.joined()
    }

    private static func expressions(_ pieces: [Piece]) -> [String] {
        var result: [String] = []
        var current: String?
        var joined = false
        for piece in pieces {
            switch piece {
            case .literal(_, let text):
                if let open = current, joined { current = open + text } else {
                    if let open = current { result.append(open) }
                    current = text
                }
                joined = false
            case .code(let text):
                guard let open = current else { continue }
                let between = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if between == "+", !joined { joined = true } else if !between.isEmpty {
                    result.append(open)
                    current = nil
                    joined = false
                }
            }
        }
        if let open = current { result.append(open) }
        return result
    }

    /// The App's Swift sources under `folder`: file name and text.
    static func files(in folder: String = "Sources/SrtFlow") -> [(name: String, source: String)] {
        var found: [(String, String)] = []
        let walker = FileManager.default.enumerator(at: URL(fileURLWithPath: folder, isDirectory: true), includingPropertiesForKeys: nil)
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "swift", let source = try? String(contentsOf: url, encoding: .utf8) else { continue }
            found.append((url.lastPathComponent, source))
        }
        return found.sorted { $0.0 < $1.0 }
    }

    private static func pieces(_ source: String) -> [Piece] {
        let s = Array(source.unicodeScalars)
        var pieces: [Piece] = []
        var code = String.UnicodeScalarView()
        func flush() {
            if !code.isEmpty { pieces.append(.code(String(code))) }
            code = String.UnicodeScalarView()
        }
        var i = 0
        while i < s.count {
            if s[i] == "/", i + 1 < s.count, s[i + 1] == "/" {
                while i < s.count, s[i] != "\n" { i += 1 }   // the newline stays code
                continue
            }
            if s[i] == "/", i + 1 < s.count, s[i + 1] == "*" {
                var depth = 0
                repeat {
                    if s[i] == "/", i + 1 < s.count, s[i + 1] == "*" { depth += 1; i += 2 }
                    else if s[i] == "*", i + 1 < s.count, s[i + 1] == "/" { depth -= 1; i += 2 }
                    else { i += 1 }
                } while depth > 0 && i < s.count
                code.append(" ")
                continue
            }
            if s[i] == "\"" || startsRawString(s, i) {
                flush()
                let (end, text) = literal(s, i)
                pieces.append(.literal(source: String(String.UnicodeScalarView(s[i..<end])), text: text))
                i = end
                continue
            }
            code.append(s[i])
            i += 1
        }
        flush()
        return pieces
    }

    /// One literal from its opening quote (or the #s before it): where it ends, and its text with escapes as written.
    private static func literal(_ s: [Unicode.Scalar], _ start: Int) -> (Int, String) {
        var i = start, hashes = 0
        while i < s.count, s[i] == "#" { hashes += 1; i += 1 }
        let multiline = i + 2 < s.count && s[i + 1] == "\"" && s[i + 2] == "\""
        i += multiline ? 3 : 1
        var text = String.UnicodeScalarView()
        while i < s.count {
            if s[i] == "\"" {
                if multiline, i + 2 < s.count, s[i + 1] == "\"", s[i + 2] == "\"", hashesFollow(s, i + 3, hashes) {
                    return (i + 3 + hashes, String(text))
                }
                if !multiline, hashesFollow(s, i + 1, hashes) { return (i + 1 + hashes, String(text)) }
                text.append(s[i])
                i += 1
                continue
            }
            if s[i] == "\\", hashesFollow(s, i + 1, hashes) {
                let after = i + 1 + hashes
                if after < s.count, s[after] == "(" {
                    let end = interpolationEnd(s, after)
                    // Kept as written, without its comments: a sentence in a comment there is not in the string (fix round 5, CXE5).
                    text.append(contentsOf: code(String(String.UnicodeScalarView(s[i..<end]))).unicodeScalars)
                    i = end
                } else {
                    text.append(contentsOf: s[i..<min(after + 1, s.count)])
                    i = after + 1
                }
                continue
            }
            if !multiline, s[i] == "\n" { return (i, String(text)) }   // not closed on its line: stop there
            text.append(s[i])
            i += 1
        }
        return (i, String(text))
    }

    private static func hashesFollow(_ s: [Unicode.Scalar], _ i: Int, _ count: Int) -> Bool {
        count == 0 || (i + count <= s.count && s[i..<(i + count)].allSatisfy { $0 == "#" })
    }

    /// From an interpolation's "(" to just past its ")": nested parentheses and string literals inside it are passed over whole.
    private static func interpolationEnd(_ s: [Unicode.Scalar], _ open: Int) -> Int {
        var depth = 0, i = open
        while i < s.count {
            if s[i] == "(" { depth += 1; i += 1 }
            else if s[i] == ")" {
                depth -= 1
                i += 1
                if depth == 0 { return i }
            } else if s[i] == "\"" || startsRawString(s, i) { i = literal(s, i).0 }
            else { i += 1 }
        }
        return i
    }

    private static func startsRawString(_ s: [Unicode.Scalar], _ i: Int) -> Bool {
        var j = i
        while j < s.count, s[j] == "#" { j += 1 }
        return j > i && j < s.count && s[j] == "\""
    }
}

/// The reader's own cases: a comment hides a sentence, a literal keeps // and /*, + joins, an interpolation's quotes and a raw string
/// do not end the literal early.
func runSwiftSourceTextChecks() {
    let source = #"""
    let a = "kept // here" + "and /* here */"  // "a comment"
    /* "block" /* nested */ "still a comment" */
    let b = "x \(f("y)")) z"
    let e = "p \(q /* hidden */) r"
    let c = #"raw "quoted" \(n)"#
    let d = """
        multi "line"
        """
    """#
    let code = SwiftSourceText.code(source)
    check(code.contains("\"kept // here\"") && !code.contains("a comment") && !code.contains("still a comment") && !code.contains("nested"),
          "the source reader drops comments and keeps literals that contain // and /*")
    let expressions = SwiftSourceText.expressions(source)
    check(expressions.contains("kept // hereand /* here */"), "literals joined with + read as one text: \(expressions)")
    check(expressions.contains(#"x \(f("y)")) z"#), "an interpolation's own quotes do not end its literal")
    check(expressions.contains(#"raw "quoted" \(n)"#), "a raw string ends only at its own quote and #")
    check(expressions.contains { $0.contains(#"multi "line""#) }, "a multi-line literal keeps its quotes")
    check(expressions.contains { $0.hasPrefix("p ") } && !expressions.contains { $0.contains("hidden") },
          "a comment inside an interpolation is not part of the literal's text")
}
