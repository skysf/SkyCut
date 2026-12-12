import Foundation

// Shared tenths-of-a-second readout for the transport and marker notes. It never seeks the player.
struct TransportReadout {
    static func label(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00.0" }
        let tenth = Int((seconds * 10).rounded())
        return String(format: "%d:%02d.%d", tenth / 600, (tenth / 10) % 60, tenth % 10)
    }
}
