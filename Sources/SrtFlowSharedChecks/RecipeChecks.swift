import Foundation
import SrtFlowShared

// Drawing part of a shot (docs/plans/2026-12-18-code-shots.md, sections 7.1, 7.3, 7.5, 7.7): a range of page seconds as
// frames, overlaying it on a recipe (also over an earlier overlay), the caps, the seam frames a part render draws again, and
// how recovery draws each encode, with a lead-in where an encode's first frame was drawn over; and the page's methods.

private func frameOf(_ t: Double) -> Int { Int((t * 24 - 1e-6).rounded(.up)) }

func runRecipeChecks() {
    runRangeChecks()
    runOverlayChecks()
    runDamagedRecipeChecks()
    runMethodChecks()
}

/// A damaged or hostile recipe (Codex CXSHOTS3 on MotionRecipe): sources out of range are named, never turned into a range
/// (a negative one trapped, a huge one allocated a set that size), and nothing is overlaid on it or capped from it.
private func runDamagedRecipeChecks() {
    for (label, source) in [("a negative source", -5), ("a huge source", Int.max), ("a source past the encodes", 7)] {
        let recipe = MotionRecipe(frameCount: 10, encodes: [.init(source: 0, firstFrame: 0), .init(source: source, firstFrame: 5)],
                                  parts: [.init(start: 0, end: 5, encode: 0), .init(start: 5, end: 10, encode: 1)])
        check(recipe.problems().contains { $0.contains("sources") }, "\(label) is named among the recipe's problems")
        checkEqual(recipe.overlay(2..<4).map(\.recipe), .failure(.broken), "\(label): nothing is overlaid on it")
        checkEqual(recipe.capProblem(pageBytes: [1, 2]), nil, "\(label): its caps are asked without trapping (the problem is the recipe's)")
    }
    let empty = MotionRecipe(frameCount: 10, encodes: [], parts: [])
    check(!empty.problems().isEmpty && empty.capProblem(pageBytes: []) == nil, "a recipe without encodes is named and its caps don't trap")
}

private func runRangeChecks() {
    checkEqual(MotionRecipe.frames(from: 1, to: 2, frameCount: 96, frameOf: frameOf), .success(24..<48), "1–2 s at 24 fps are frames 24..<48")
    checkEqual(MotionRecipe.frames(from: 1.01, to: 1.02, frameCount: 96, frameOf: frameOf), .failure(.empty), "a range between two frames covers none")
    checkEqual(MotionRecipe.frames(from: 0, to: 4, frameCount: 96, frameOf: frameOf), .failure(.whole), "a range over every frame is a whole render")
    checkEqual(MotionRecipe.frames(from: 2, to: 1, frameCount: 96, frameOf: frameOf), .failure(.outside), "from after to is refused")
    checkEqual(MotionRecipe.frames(from: -1, to: 1, frameCount: 96, frameOf: frameOf), .failure(.outside), "a range before 0 s is refused")
    checkEqual(MotionRecipe.frames(from: .nan, to: 1, frameCount: 96, frameOf: frameOf), .failure(.outside), "NaN is refused")
    checkEqual(MotionRecipe.frames(from: 4, to: 5, frameCount: 96, frameOf: frameOf), .failure(.outside), "a range past the shot is refused")
    checkEqual(MotionRecipe.frames(from: 3, to: 9, frameCount: 96, frameOf: frameOf), .success(72..<96), "a range running past the end stops at the last frame")

    checkEqual(MotionRecipe.seamFrames(around: 24..<48, frameCount: 96), [22, 23, 48, 49], "two seam frames each side")
    checkEqual(MotionRecipe.seamFrames(around: 1..<48, frameCount: 96), [0, 48, 49], "only frames inside the shot")
    checkEqual(MotionRecipe.seamFrames(around: 24..<95, frameCount: 96), [22, 23, 95], "…at the end too")
}

private func runOverlayChecks() {
    let whole = MotionRecipe.whole(frameCount: 96)
    check(whole.problems().isEmpty, "a whole render is a valid recipe")
    checkEqual(whole.overlay(0..<96).map(\.recipe), .failure(.whole), "overlaying every frame is refused")
    checkEqual(whole.overlay(90..<97).map(\.recipe), .failure(.outside), "overlaying past the end is refused")

    guard case .success(let first) = whole.overlay(48..<72) else { return check(false, "a range overlays a whole render") }
    checkEqual(first.recipe.parts, [.init(start: 0, end: 48, encode: 1), .init(start: 48, end: 72, encode: 0), .init(start: 72, end: 96, encode: 1)],
               "the range is a part of its own; the frames around it keep the first encode")
    checkEqual(first.recipe.encodes, [.init(source: 0, firstFrame: 48), .init(source: 1, firstFrame: 0)],
               "the new page is source 0 and its encode starts at the range")
    checkEqual(first.sources, [nil, 0], "the old page is now the earlier source 1")
    check(first.recipe.problems().isEmpty, "the composite recipe is valid: \(first.recipe.problems())")
    checkEqual(first.recipe.encodePlans(), [.init(source: 0, firstFrame: 48, frames: [48..<72], leadIn: false),
                                           .init(source: 1, firstFrame: 0, frames: [0..<48, 72..<96], leadIn: false)],
               "recovery draws each encode with its frames; the first encode still starts at 0")

    // A second range over frame 0 and into the first range: the first encode's first frame is drawn over, so recovery
    // draws it first (marked when the movie has alpha) without keeping it; the second encode keeps its boundary at 48.
    guard case .success(let second) = first.recipe.overlay(0..<60) else { return check(false, "a range overlays a composite") }
    checkEqual(second.recipe.parts, [.init(start: 0, end: 60, encode: 0), .init(start: 60, end: 72, encode: 1), .init(start: 72, end: 96, encode: 2)],
               "parts keep their encodes and order after an overlapping overlay")
    checkEqual(second.sources, [nil, 0, 1], "both earlier pages are kept, newest first")
    checkEqual(second.recipe.encodePlans().map(\.leadIn), [false, true, true],
               "encodes whose first frame was drawn over are drawn from it again as a lead-in")
    check(second.recipe.problems().isEmpty, "the second composite is valid: \(second.recipe.problems())")

    // A range over everything the first page still draws drops it and its encode.
    guard case .success(let third) = first.recipe.overlay(30..<96) else { return check(false, "a range overlays the tail") }
    checkEqual(third.recipe.encodes, [.init(source: 0, firstFrame: 30), .init(source: 1, firstFrame: 0)], "the encode drawn over entirely goes")
    checkEqual(third.sources, [nil, 1], "…and so does its page, which draws no frame any more")
    checkEqual(third.recipe.parts.count, 2, "two parts remain")

    var many = MotionRecipe.whole(frameCount: 96)
    for start in stride(from: 4, to: 40, by: 8) {
        if case .success(let next) = many.overlay(start..<(start + 2)) { many = next.recipe }
    }
    check(many.capProblem(pageBytes: Array(repeating: 10, count: many.sourceCount))?.contains("parts") == true,
          "eleven parts are past the cap of eight")
    check(first.recipe.capProblem(pageBytes: [10, 1_048_577])?.contains("KB") == true, "earlier pages over 1 MB are past the cap")
    check(first.recipe.capProblem(pageBytes: [5_000_000, 1_000]) == nil, "the newest page's size doesn't count")
    var sources = MotionRecipe.whole(frameCount: 96)
    for start in [10, 14, 18, 22] { if case .success(let next) = sources.overlay(start..<(start + 4)) { sources = next.recipe } }
    checkEqual(sources.parts.count, 6, "four ranges in a row make six parts")
    check(sources.capProblem(pageBytes: Array(repeating: 10, count: sources.sourceCount))?.contains("earlier pages") == true,
          "four earlier pages are past the cap of three")

    var broken = first.recipe
    broken.parts[1].start = 50
    check(!broken.problems().isEmpty, "a gap between parts is not a recipe")
    broken = first.recipe
    broken.encodes[0].firstFrame = 60
    check(broken.problems().contains { $0.contains("after its first part") }, "an encode starting after its first part is not a recipe")
    broken = first.recipe
    broken.encodes.append(.init(source: 2, firstFrame: 0))
    check(broken.problems().contains { $0.contains("gives no frame") }, "an unused encode is not a recipe")
}

private func runMethodChecks() {
    let tag = #"<meta name="skycut-methods" content="webgpu webgl2 2d">"#
    checkEqual(MotionMethods.declared(in: "<html><head>\(tag)</head></html>"), .methods([.webgpu, .webgl2, .canvas2d]), "the tag is read, best first")
    checkEqual(MotionMethods.declared(in: "<p>no tag</p>"), .none, "a page without the tag declares nothing")
    checkEqual(MotionMethods.declared(in: #"<META CONTENT='webgl2 2d' NAME=skycut-methods />"#), .methods([.webgl2, .canvas2d]),
               "upper case, single quotes, attributes in any order and an unquoted name are read (a slash right after it would belong to it, as in a browser)")
    checkEqual(MotionMethods.declared(in: "<!-- \(tag) --><script>const s = '\(tag)';</script>"), .none,
               "a tag inside a comment or a script is not a tag")
    checkEqual(MotionMethods.declared(in: #"<metadata name="skycut-methods" content="webgpu">"#), .none, "another element is not the tag")
    check(MotionMethods.declared(in: tag + tag) == .malformed("The page has 2 skycut-methods meta tags; keep one."), "two tags are malformed")
    if case .malformed(let why) = MotionMethods.declared(in: #"<meta name="skycut-methods" content="webgpu metal">"#) {
        check(why.contains("'metal'"), "an unknown method is malformed, by name")
    } else { check(false, "an unknown method is malformed") }
    if case .malformed = MotionMethods.declared(in: #"<meta name="skycut-methods" content="2d 2d">"#) {} else { check(false, "a repeated method is malformed") }
    if case .malformed = MotionMethods.declared(in: #"<meta name="skycut-methods" content=" ">"#) {} else { check(false, "an empty list is malformed") }

    let ladder: [MotionMethod] = [.webgpu, .webgl2, .canvas2d]
    checkEqual(MotionMethods.choose(ladder, available: [.webgpu, .webgl2]), .webgpu, "the best method this Mac has")
    checkEqual(MotionMethods.choose(ladder, available: [.webgl2]), .webgl2, "without WebGPU (macOS 15's case), WebGL2")
    checkEqual(MotionMethods.choose(ladder, available: [.webgpu, .webgl2], failed: [.webgpu]), .webgl2, "a failed method steps down")
    checkEqual(MotionMethods.choose(ladder, available: [], failed: [.webgpu, .webgl2]), .canvas2d, "2d is always there")
    checkEqual(MotionMethods.choose([.webgpu], available: [.webgl2]), nil, "a page naming only WebGPU can't be drawn without it")
}
