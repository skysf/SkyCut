import Foundation

// **No rendering API in what the person reads** (code-shots plan 8.4; user, 2026-12-17: users never see the word WebGPU): no key
// or value of any string table, in any language, names WebGPU or WebGL (WebGL2 included), whatever the case. SkyCut tells the
// person about a simpler drawing or a drawing that failed in plain kinds (`MotionMethodNote`, `MotionCapabilityWords`); the AI
// reads the helper's own text. main.swift runs this.

/// What must not appear, matched without regard to case.
let renderingAPINames = ["webgpu", "webgl"]

/// Fails each entry of each language's tables that names a rendering API, with the file and the line. Returns how many failed.
func renderingNameFailures(tables: [String], languages: [String], resources: String) -> Int {
    let cwd = FileManager.default.currentDirectoryPath + "/"
    var failures = 0, checked = 0
    for language in languages {
        for file in tables {
            let path = "\(resources)/\(language).lproj/\(file)"
            let shown = path.hasPrefix(cwd) ? String(path.dropFirst(cwd.count)) : path
            guard let parsed = table(at: path) else {
                print("FAIL \(shown) can't be read, so it wasn't checked for rendering API names")
                failures += 1
                continue
            }
            let lines = Dictionary(entryLines(inRawTableAt: path).map { ($0.key, $0.line) }, uniquingKeysWith: { first, _ in first })
            for (key, value) in parsed {
                checked += 1
                for name in renderingAPINames where (key + "\u{1}" + value).lowercased().contains(name) {
                    print("FAIL \(shown):\(lines[key] ?? 0): names \(name) (key \"\(key.prefix(70))\"): say a plain kind instead (MotionCapabilityWords)")
                    failures += 1
                }
            }
        }
    }
    if failures == 0 { print("All \(checked) entries name no rendering API (\(renderingAPINames.joined(separator: ", ")))." ) }
    return failures
}
