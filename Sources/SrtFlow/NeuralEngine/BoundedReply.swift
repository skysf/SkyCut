import Foundation

// MARK: - One reply within a deadline from async work that may never answer (Neural Engine plan section 7.4)
//
// What it covers: runs an async operation in a task of its own and answers the caller exactly once with the first of: its
// result, nil when `seconds` pass (timed on a queue of its own; a result that comes after them is none, whenever the timer
// fires), or nil when the caller is cancelled. With a nil answer the operation's task is cancelled: it stops where it can and
// must clean up after itself (listen's words return their speech model's reservation when they end); whatever line or slot it
// holds stays held until it returns. Not a task group, which would wait for its child.
// What it doesn't: Neural Engine attempts and slots (NeuralWork, for work that blocks a thread).

enum BoundedReply {
    private static let timers = DispatchQueue(label: "SrtFlow.BoundedReply.timers", qos: .userInitiated)

    static func within<T: Sendable>(_ seconds: Double, _ operation: @escaping @Sendable () async -> T) async -> T? {
        let reply = OneShot<T>()
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        let task = Task {
            let result = await operation()
            reply.resolve(ProcessInfo.processInfo.systemUptime < deadline ? result : nil)
        }
        @Sendable func giveUp() {
            reply.resolve(nil)
            task.cancel()
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                reply.attach(continuation)
                timers.asyncAfter(deadline: .now() + max(0, seconds)) { giveUp() }
            }
        } onCancel: { giveUp() }
    }

    /// A continuation resumed exactly once, whoever comes first (an answer before the continuation is kept for it).
    private final class OneShot<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T?, Never>?
        private var early: T??
        private var done = false

        func attach(_ continuation: CheckedContinuation<T?, Never>) {
            let ready: T?? = lock.withLock {
                if let early { return early }
                self.continuation = continuation
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }

        func resolve(_ value: T?) {
            let waiting: CheckedContinuation<T?, Never>? = lock.withLock {
                guard !done else { return nil }
                done = true
                if let continuation {
                    self.continuation = nil
                    return continuation
                }
                early = .some(value)
                return nil
            }
            waiting?.resume(returning: value)
        }
    }
}
