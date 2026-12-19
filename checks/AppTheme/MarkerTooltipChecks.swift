import AppKit
import SwiftUI

// Measure the panel's SwiftUI content without a screen. The graphical check covers
// placement and appearance, and project-file-wiring checks the path from a cap.
@MainActor
enum MarkerTooltipChecks {
    static func run(_ check: (Bool, String) -> Void) {
        let time = "2:35.4"
        func size(_ note: String, height: CGFloat = 900) -> CGSize {
            let content = TooltipContent(message: .marker(time, note), available: CGSize(width: 1280, height: height))
            return NSHostingView(rootView: content).fittingSize
        }
        func textSize(_ text: Text) -> CGSize {
            NSHostingView(rootView: text.font(.system(size: 12)).fixedSize()).fittingSize
        }
        let clock = textSize(Text(verbatim: time).monospacedDigit().fontWeight(.semibold))
        let empty = size("")
        check(abs(empty.width - clock.width - 16) <= 1 && abs(empty.height - clock.height - 10) <= 1,
              "Empty marker fits the time alone, got \(empty) for \(clock)")
        let short = "Lower the wind"
        let single = textSize(Text(verbatim: short))
        let small = size(short)
        check(size(" \n \(short) \r\n\n") == small && size(" \t\n") == empty,
              "Outer whitespace adds no lines to a marker tooltip")
        check(size("\(short)\n\n\(short)").height > size("\(short)\n\(short)").height,
              "Keep blank lines inside the note")
        check(abs(small.width - single.width - 16) <= 1 && abs(small.height - empty.height - single.height - 2) <= 1,
              "Short marker hugs its note, got \(small) for \(single)")
        let note = String(repeating: "Lower the wind just before the first cut. ", count: 8)
        let wrapped = NSHostingView(rootView: Text(verbatim: note).font(.system(size: 12))
            .frame(width: 204).fixedSize(horizontal: false, vertical: true)).fittingSize
        let long = size(note)
        check(long.width == 220 && wrapped.height > 3 * single.height && abs(long.height - empty.height - 2 - wrapped.height) <= 1,
              "Long marker fits every wrapped line at 220 pt, got \(long) for \(wrapped)")
        let wide = size(note, height: long.height - 10)
        check(wide.width > 220 && wide.width <= 420 && wide.height < long.height - 10,
              "Marker widens before truncating, got \(wide)")
        let tall = size(String(repeating: note + "\n", count: 9), height: 160)
        check(tall.width == 420 && tall.height <= 160 && tall.height > 130,
              "Oversized marker fits the available screen, got \(tall)")

        let block = TooltipTarget(frame: CGRect(x: 0, y: 0, width: 120, height: 42), isMarker: false)
        let cap = TooltipTarget(frame: CGRect(x: 8, y: 28, width: 14, height: 14), isMarker: true)
        let pointer = CGPoint(x: 15, y: 34)
        check(cap.canReplace(block, pointer: pointer) && !block.canReplace(cap, pointer: pointer),
              "The marker wins in either hover order")
        check(block.canReplace(cap, pointer: CGPoint(x: 23, y: 34)), "The block can replace a departed marker")
        let inner = TooltipTarget(frame: cap.frame, isMarker: false)
        check(inner.canReplace(block, pointer: pointer) && !block.canReplace(inner, pointer: pointer),
              "The same rule holds for nested ordinary controls")

        // Named places on one control (TooltipParts): measured from its top left, the pointer from the screen's bottom left.
        let places = [CGRect(x: 70, y: 15, width: 10, height: 25), CGRect(x: 76, y: 30, width: 10, height: 10)]
            .map { TooltipPart(frame: $0) { Text(verbatim: "Moment") } }
        let control = CGRect(x: 100, y: 500, width: 150, height: 40)
        func place(_ x: Double, _ y: Double) -> CGRect? {
            TooltipParts.place(under: CGPoint(x: 100 + x, y: 540 - y), on: control, among: places)?.frame
        }
        check(place(72, 20) == places[0].frame && place(84, 35) == places[1].frame, "The place under the pointer, from the control's top left")
        check(place(78, 35) == places[1].frame, "Where two overlap, the later one lies on top")
        check(place(72, 10) == nil && place(120, 20) == nil, "Nothing beside them")
    }
}
