import Combine
import Foundation

// Shared tenths-of-a-second readout for the transport and marker notes. It never seeks the player.
struct TransportReadout: Equatable {
    let text: String
    let isPeek: Bool

    init(time: Double, peek: Double?) {
        text = Self.label(peek ?? time)
        isPeek = peek != nil
    }

    // Both properties publish before assignment. Combine their delivered values
    // so entering or leaving a hover in the same tenth still changes the mark.
    static func updates(of clock: PlayerClock) -> some Publisher<Self, Never> {
        clock.$time.combineLatest(clock.$peekTime)
            .map { Self(time: $0, peek: $1) }
            .removeDuplicates()
    }

    static func label(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00.0" }
        let tenth = Int((seconds * 10).rounded())
        return String(format: "%d:%02d.%d", tenth / 600, (tenth / 10) % 60, tenth % 10)
    }
}
