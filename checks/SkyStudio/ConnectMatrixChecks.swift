import Foundation

// One-click «Connect Sky Studio»: the answer matrix route by route (Codex on PR #604, round 1 finding 4, round 2 finding 5), pure.
// Every exact (HTTP status, code / fields) pair of Sky Studio #293's contract is definite; everything else — no reply, another
// 2xx, a 3xx whatever its body says, a code with the wrong status, fields that disagree, a 5xx — is unknown: a candidate is kept and
// asked again, a poll keeps polling, a revoke is not confirmed.

private func reply(_ status: Int, _ body: String) -> SkyStudioConnectReply { .http(status, Data(body.utf8)) }

private func refusal(_ status: Int, _ code: String, _ extra: String = "") -> SkyStudioConnectReply {
    reply(status, #"{"error": {"code": "\#(code)", "message": "Sky Studio says \#(code)."\#(extra)}}"#)
}

func runConnectMatrixChecks() {
    pollMatrix()
    confirmMatrix()
    cancelMatrix()
    revokeMatrix()
}

private func pollMatrix() {
    let poll = SkyStudioConnectMatrix.poll
    checkEqual(poll(reply(200, #"{"status": "pending", "interval": 3, "expires_in": 512}"#)), .pending(interval: 3, expiresIn: 512), "poll 200 pending")
    checkEqual(poll(reply(200, #"{"status": "approved", "key": "\#(connectKey)", "confirm_within": 600}"#)),
               .approved(key: connectKey, confirmWithin: 600), "poll 200 approved")
    checkEqual(poll(refusal(409, "connect_used")), .ended(.didNotFinish, cancel: true), "poll 409 connect_used: ended, cancel")
    checkEqual(poll(refusal(403, "connect_denied")), .ended(.denied, cancel: false), "poll 403 connect_denied")
    checkEqual(poll(refusal(403, "connect_locked")), .ended(.locked, cancel: false), "poll 403 connect_locked")
    checkEqual(poll(refusal(410, "connect_expired")), .ended(.expired, cancel: false), "poll 410 connect_expired")
    checkEqual(poll(refusal(410, "connect_cancelled")), .ended(.didNotFinish, cancel: false), "poll 410 connect_cancelled")
    checkEqual(poll(refusal(404, "not_found")), .ended(.didNotFinish, cancel: false), "poll 404 not_found")
    checkEqual(poll(refusal(429, "slow_down", #", "interval": 5"#)), .slowDown(interval: 5), "poll 429 slow_down")
    checkEqual(poll(refusal(429, "rate_limited", #", "retry_after": 9"#)), .wait(9), "poll 429 rate_limited: wait retry_after")
    checkEqual(poll(refusal(503, "retry_later", #", "retry_after": 1"#)), .wait(2), "poll 503 retry_later: at least 2 s")
    if case .ended(.updateRequired, true) = poll(refusal(426, "upgrade_required")) {} else { check(false, "poll 426: ended, cancel") }
    let unknown: [(SkyStudioConnectReply, String)] = [
        (.none, "no reply"), (reply(202, #"{"status": "pending"}"#), "another 2xx"),
        (reply(200, #"{"status": "approved", "key": "not a key"}"#), "approved without a real key"),
        (reply(200, #"{"status": "done"}"#), "a status that is not the contract's"), (reply(307, #"{"status": "pending"}"#), "a 3xx"),
        (refusal(403, "connect_used"), "a code with the wrong status"), (refusal(409, "too_many_keys"), "not a poll answer"),
        (refusal(500, "server_error"), "a 5xx"), (reply(404, "<html>gateway</html>"), "a 404 page that is not Sky Studio's")
    ]
    for (answer, name) in unknown { checkEqual(poll(answer), .unreachable, "poll, \(name): no answer, polling goes on") }
}

private func confirmMatrix() {
    let confirm = SkyStudioConnectMatrix.confirm
    checkEqual(confirm(reply(200, #"{"confirmed": true, "revoked": 1}"#)), .confirmed, "confirm 200 committed now")
    checkEqual(confirm(reply(200, #"{"confirmed": true, "revoked": 0}"#)), .confirmed, "confirm 200 committed now, nothing revoked")
    checkEqual(confirm(reply(200, #"{"confirmed": true, "repeat": true}"#)), .confirmed, "confirm 200 committed earlier (repeat)")
    checkEqual(confirm(refusal(410, "connect_revoked")), .revoked, "confirm 410 connect_revoked")
    checkEqual(confirm(refusal(410, "connect_expired")), .ended(.expired), "confirm 410 connect_expired")
    checkEqual(confirm(refusal(410, "connect_cancelled")), .ended(.didNotFinish), "confirm 410 connect_cancelled")
    checkEqual(confirm(refusal(403, "connect_denied")), .ended(.denied), "confirm 403 connect_denied")
    checkEqual(confirm(refusal(403, "connect_locked")), .ended(.locked), "confirm 403 connect_locked")
    checkEqual(confirm(refusal(409, "too_many_keys", #", "limit": 10"#)), .ended(.tooManyKeys(10)), "confirm 409 too_many_keys")
    checkEqual(confirm(refusal(404, "not_found")), .ended(.didNotFinish), "confirm 404 not_found")
    if case .upgradeRequired = confirm(refusal(426, "upgrade_required")) {} else { check(false, "confirm 426: the cancel decides") }
    checkEqual(confirm(refusal(429, "rate_limited", #", "retry_after": 5"#)), .retry(after: 5), "confirm 429 rate_limited")
    checkEqual(confirm(refusal(503, "retry_later", #", "retry_after": 2"#)), .retry(after: 2), "confirm 503 retry_later")
    let unknown: [(SkyStudioConnectReply, String)] = [
        (.none, "no reply"), (reply(202, #"{"confirmed": true, "revoked": 1}"#), "another 2xx with the right fields"),
        (reply(200, "{}"), "an empty object"), (reply(200, #"{"confirmed": true}"#), "neither revoked nor repeat"),
        (reply(200, #"{"confirmed": false, "revoked": 0}"#), "confirmed false"),
        (reply(200, #"{"confirmed": true, "repeat": true, "revoked": 1}"#), "fields that disagree"),
        (reply(200, "<html>gateway</html>"), "a page"), (refusal(307, "not_found"), "a 3xx carrying not_found"),
        (refusal(409, "connect_revoked"), "a code with the wrong status"), (refusal(500, "connect_expired"), "a 5xx carrying a code"),
        (refusal(503, "connect_revoked"), "a 503 carrying a code"), (refusal(401, "invalid_key"), "401 (not in the contract)"),
        (refusal(400, "invalid_request"), "400 invalid_request"), (reply(404, "<html>no</html>"), "a 404 page")
    ]
    for (answer, name) in unknown {
        checkEqual(confirm(answer), .retry(after: nil), "confirm, \(name): no answer, the candidate kept and asked again")
    }
}

private func cancelMatrix() {
    let cancel = SkyStudioConnectMatrix.cancel
    checkEqual(cancel(reply(200, #"{"cancelled": true, "status": "cancelled"}"#)), .cancelled, "cancel 200: this call ended it")
    checkEqual(cancel(reply(200, #"{"cancelled": true, "status": "expired"}"#)), .cancelled, "cancel 200: ended it, expired before pickup")
    checkEqual(cancel(reply(200, #"{"cancelled": false, "status": "confirmed"}"#)), .confirmed, "cancel 200: too late, committed")
    checkEqual(cancel(reply(200, #"{"cancelled": false, "status": "revoked"}"#)), .revoked, "cancel 200: committed and revoked since")
    for status in ["cancelled", "denied", "failed"] {
        checkEqual(cancel(reply(200, #"{"cancelled": false, "status": "\#(status)"}"#)), .ended, "cancel 200: ended before (\(status))")
    }
    checkEqual(cancel(refusal(404, "not_found")), .ended, "cancel 404 not_found")
    checkEqual(cancel(refusal(429, "rate_limited", #", "retry_after": 4"#)), .unreachable(after: 4), "cancel 429: ask again later")
    checkEqual(cancel(refusal(503, "retry_later", #", "retry_after": 2"#)), .unreachable(after: 2), "cancel 503: ask again")
    let unknown: [(SkyStudioConnectReply, String)] = [
        (.none, "no reply"), (reply(200, #"{"cancelled": true, "status": "confirmed"}"#), "fields that disagree"),
        (reply(200, #"{"cancelled": false, "status": "expired"}"#), "not a pair the contract sends"),
        (reply(200, #"{"cancelled": false, "status": "pending"}"#), "a status that ends nothing"),
        (reply(200, #"{"status": "cancelled"}"#), "no cancelled field"), (reply(200, "{}"), "an empty object"),
        (reply(202, #"{"cancelled": true, "status": "cancelled"}"#), "another 2xx"), (reply(307, "{}"), "a 3xx"),
        (reply(404, "<html>no</html>"), "a 404 page that is not Sky Studio's"), (refusal(410, "not_found"), "a code with the wrong status"),
        (refusal(500, "server_error"), "a 5xx")
    ]
    for (answer, name) in unknown { checkEqual(cancel(answer), .unreachable(after: nil), "cancel, \(name): no answer, kept for later") }
}

private func revokeMatrix() {
    let revoke = SkyStudioConnectMatrix.revoke
    checkEqual(revoke(reply(200, #"{"revoked": true}"#)), .revoked, "revoke 200 revoked")
    checkEqual(revoke(reply(200, #"{"revoked": true, "already": true}"#)), .revoked, "revoke 200 already (a race)")
    checkEqual(revoke(refusal(409, "not_connect_key")), .notConnectKey, "revoke 409 not_connect_key")
    checkEqual(revoke(refusal(401, "invalid_key")), .alreadyRevoked, "revoke 401 invalid_key")
    let unknown: [(SkyStudioConnectReply, String)] = [
        (.none, "no reply"), (reply(200, "{}"), "no revoked: true"), (reply(200, #"{"revoked": true, "already": false}"#), "already false"),
        (reply(202, #"{"revoked": true}"#), "another 2xx"), (refusal(400, "invalid_key"), "invalid_key with the wrong status"),
        (refusal(500, "invalid_key"), "a 5xx carrying invalid_key"), (refusal(401, "not_connect_key"), "not_connect_key with the wrong status"),
        (reply(307, #"{"revoked": true}"#), "a 3xx")
    ]
    for (answer, name) in unknown { checkEqual(revoke(answer), .unreachable, "revoke, \(name): not confirmed") }
}
