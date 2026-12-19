import Foundation

// MARK: - A stored value few of its holders have, kept behind one reference
//
// What it covers: an optional property that is nil for almost every holder, or large and seldom read: a clip's web-motion record, an item's
// tie to a code shot's moment. Stored inline, its fields are copied, counted and compared with every copy of the holder, and the timeline
// copies and compares its clips for everything it does (an edit, a scroll, a receipt): 200 bytes more in a clip made all of it 7 to 20 %
// slower (2026-12-19, docs/bugfixes/2026-12-19-code-shots-slowed-every-round.md). Boxed, the holder is one reference larger, a copy counts
// that one, and two copies with the same box are equal at a glance.
// It reads, writes, compares and hashes as the plain optional it wraps (but two copies of one box are equal whatever is in it, a NaN too). A box
// never changes: setting makes a new one, so no copy ever sees another's change. `Mirror` shows the property as `_name`.
// What it doesn't: how the value is written to the project file (its holder's own Codable).

@propertyWrapper
public struct Boxed<Value: Hashable & Sendable>: Hashable, Sendable {
    @usableFromInline final class Box: Sendable {
        @usableFromInline let value: Value

        @usableFromInline init(_ value: Value) { self.value = value }
    }

    @usableFromInline var box: Box?

    @inlinable public init() { box = nil }

    @inlinable public init(wrappedValue: Value?) { box = wrappedValue.map { Box($0) } }

    @inlinable public var wrappedValue: Value? {
        get { box?.value }
        set { box = newValue.map { Box($0) } }
    }

    /// Whether there is a value, without reading it.
    @inlinable public var isSet: Bool { box != nil }

    @inlinable public static func == (lhs: Self, rhs: Self) -> Bool { lhs.box === rhs.box || lhs.box?.value == rhs.box?.value }

    @inlinable public func hash(into hasher: inout Hasher) { hasher.combine(box?.value) }
}
