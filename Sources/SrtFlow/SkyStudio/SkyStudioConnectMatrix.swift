import Foundation
import SrtFlowMCPKit

// MARK: - One-click Connect: the answer matrix, route by route (pure)
//
// What this owns (Codex on PR #604, round 1 finding 4, round 2 finding 5): what an HTTP reply to connect/poll, connect/confirm,
// connect/cancel and key/revoke means. Only the exact (HTTP status, code / fields) pairs of Sky Studio #293's contract
// (docs/agents/skycut-api.md «Connect», api/_utils/skycut/connect.ts and the migration's outcomes at 9a2ff81f) are definite;
// anything else — no reply, another 2xx, a 3xx (refused, never followed) whatever its body says, a code with the wrong status,
// fields that disagree, a 5xx — is unknown: a candidate is kept and asked again, a poll keeps polling, a revoke is not confirmed.
// Not this file: sending them (SkyStudioConnectAPI), what the runner does with them (SkyStudioConnectAnswers, the resolver).

/// One Connect POST's reply as it came: none at all (the network, a timeout), or an HTTP status and its body.
enum SkyStudioConnectReply: Equatable, Sendable {
    case none
    case http(Int, Data)

    /// The 2xx body's JSON object, for a status that must be exactly `status`.
    func object(_ status: Int) -> JSONValue? {
        guard case .http(status, let data) = self, let value = try? JSONValue.decode(data), case .object = value else { return nil }
        return value
    }

    /// Sky Studio's error envelope (`{"error": {"code", "message", …}}`) under exactly `status` with exactly `code`.
    func error(_ status: Int, _ code: String) -> SkyStudioServerError? {
        guard case .http(status, let data) = self, case .server(let refusal) = SkyStudioAPI.failure(status: status, data: data),
              refusal.code == code else { return nil }
        return refusal
    }
}

enum SkyStudioConnectMatrix {
    typealias Code = SkyStudioConnectFlow.Code

    // MARK: connect/poll

    static func poll(_ reply: SkyStudioConnectReply) -> SkyStudioConnectPoll {
        if let body = reply.object(200) {
            switch body["status"]?.stringValue {
            case "pending"?:
                return .pending(interval: body["interval"]?.doubleValue, expiresIn: body["expires_in"]?.doubleValue)
            case "approved"?:
                guard let key = body["key"]?.stringValue, SkyStudioKey.normalized(key) == key else { return .unreachable }
                return .approved(key: key, confirmWithin: body["confirm_within"]?.doubleValue ?? 600)
            default:
                return .unreachable
            }
        }
        if reply.error(409, Code.used) != nil { return .ended(.didNotFinish, cancel: true) }
        if reply.error(403, Code.denied) != nil { return .ended(.denied, cancel: false) }
        if reply.error(403, Code.locked) != nil { return .ended(.locked, cancel: false) }
        if reply.error(410, Code.expired) != nil { return .ended(.expired, cancel: false) }
        if reply.error(410, Code.cancelled) != nil { return .ended(.didNotFinish, cancel: false) }
        if reply.error(404, Code.notFound) != nil { return .ended(.didNotFinish, cancel: false) }
        if let slow = reply.error(429, Code.slowDown) { return .slowDown(interval: slow.fields["interval"]?.doubleValue) }
        if let wait = reply.error(429, Code.rateLimited) ?? reply.error(503, Code.retryLater) {
            return .wait(max(2, retryAfter(wait) ?? 2))
        }
        if let update = reply.error(426, SkyStudioServerError.upgradeRequired) {
            return .ended(.updateRequired(update.message, update.downloadURL), cancel: true)
        }
        return .unreachable
    }

    // MARK: connect/confirm

    /// 200 `{confirmed: true, revoked: n}` (committed now) or `{confirmed: true, repeat: true}` (committed earlier, still active).
    static func confirm(_ reply: SkyStudioConnectReply) -> SkyStudioConnectConfirm {
        if let body = reply.object(200) {
            let now = body["repeat"] == nil && (body["revoked"]?.doubleValue).map { $0 >= 0 } == true
            let earlier = body["repeat"]?.boolValue == true && body["revoked"] == nil
            return body["confirmed"]?.boolValue == true && (now || earlier) ? .confirmed : .retry(after: nil)
        }
        if reply.error(410, Code.revoked) != nil { return .revoked }
        if reply.error(410, Code.expired) != nil { return .ended(.expired) }
        if reply.error(410, Code.cancelled) != nil { return .ended(.didNotFinish) }
        if reply.error(403, Code.denied) != nil { return .ended(.denied) }
        if reply.error(403, Code.locked) != nil { return .ended(.locked) }
        if let full = reply.error(409, Code.tooManyKeys) { return .ended(.tooManyKeys(limit(full))) }
        if reply.error(404, Code.notFound) != nil { return .ended(.didNotFinish) }
        if let update = reply.error(426, SkyStudioServerError.upgradeRequired) {
            return .upgradeRequired(update.message, update.downloadURL)
        }
        if let wait = reply.error(429, Code.rateLimited) ?? reply.error(503, Code.retryLater) { return .retry(after: retryAfter(wait)) }
        return .retry(after: nil)
    }

    // MARK: connect/cancel

    /// The request statuses a cancel reports for a request that had ended before it, without a commit.
    static let endedBefore: Set<String> = ["cancelled", "denied", "failed"]

    /// 200 `{cancelled, status}`: this call ended it (`cancelled: true` with `cancelled` or `expired`), too late (`cancelled:
    /// false` with `confirmed`: committed, its key active), committed and revoked since (`revoked`), ended before without a commit
    /// (`cancelled`, `denied`, `failed`); 404 `not_found` (no such request, and none committed for the candidate sent).
    static func cancel(_ reply: SkyStudioConnectReply) -> SkyStudioConnectCancel {
        if let body = reply.object(200) {
            guard case .bool(let ended)? = body["cancelled"], let status = body["status"]?.stringValue else { return .unreachable(after: nil) }
            switch (ended, status) {
            case (true, "cancelled"), (true, "expired"): return .cancelled
            case (false, "confirmed"): return .confirmed
            case (false, "revoked"): return .revoked
            case (false, let status) where endedBefore.contains(status): return .ended
            default: return .unreachable(after: nil)
            }
        }
        if reply.error(404, Code.notFound) != nil { return .ended }
        if let wait = reply.error(429, Code.rateLimited) ?? reply.error(503, Code.retryLater) { return .unreachable(after: retryAfter(wait)) }
        return .unreachable(after: nil)
    }

    // MARK: key/revoke

    /// 200 `{revoked: true}` (`already: true` after a race); 409 `not_connect_key`; 401 `invalid_key` (revoked before).
    static func revoke(_ reply: SkyStudioConnectReply) -> SkyStudioConnectRevoke {
        if let body = reply.object(200) {
            let already = body["already"]
            return body["revoked"]?.boolValue == true && (already == nil || already?.boolValue == true) ? .revoked : .unreachable
        }
        if reply.error(409, Code.notConnectKey) != nil { return .notConnectKey }
        if reply.error(401, SkyStudioServerError.invalidKey) != nil { return .alreadyRevoked }
        return .unreachable
    }

    private static func retryAfter(_ refusal: SkyStudioServerError) -> TimeInterval? { refusal.fields["retry_after"]?.doubleValue }

    private static func limit(_ refusal: SkyStudioServerError) -> Int {
        refusal.fields["limit"]?.doubleValue.map { Int($0) } ?? SkyStudioConnectFlow.defaultKeyLimit
    }
}
