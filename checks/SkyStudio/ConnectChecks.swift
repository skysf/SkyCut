import Foundation
import SrtFlowMCPKit

// One-click «Connect Sky Studio» (CONNECT0 Revision 1 §7.2), the pure rules and the five routes on the fake Sky Studio
// (SkyStudioStub: no network, no keychain). The runner, the install credential, Disconnect and the launch's confirm are in
// ConnectRunnerChecks. Contract: CONNECT0 §2; docs/architecture/sky-studio-account.md "Connect".

let connectBase = URL(string: "http://127.0.0.1:9/skystudio-check/api/skycut/v1")!
let connectMachine = String(repeating: "a", count: 64)
let connectRequestID = "q8Jx" + String(repeating: "R", count: 39)
let connectVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
let connectKey = "sk-" + String(repeating: "C", count: 43)

func connectAPI() -> SkyStudioAPI {
    SkyStudioAPI(session: SkyStudioStub.session, base: connectBase, version: "0.18.90-local+7", machine: connectMachine)
}

func connectJSON(_ body: Data?) -> [String: Any] {
    (body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
}

func connectServerError(_ status: Int, _ code: String, _ fields: [String: JSONValue] = [:]) -> SkyStudioFailure {
    .server(SkyStudioServerError(status: status, code: code, message: "Sky Studio says \(code).", fields: fields))
}

func runConnectFlowChecks() {
    // RFC 7636 Appendix B: the verifier's S256 challenge.
    checkEqual(SkyStudioConnectFlow.challenge(for: connectVerifier), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "RFC 7636 S256 vector")
    let one = SkyStudioConnectSecret.make(), two = SkyStudioConnectSecret.make()
    check(one?.verifier.count == 43 && SkyStudioConnectFlow.isToken(one?.verifier ?? "", length: 43...43), "a verifier is 32 random bytes, base64url")
    check(one != nil && one != two, "two attempts never share a verifier")
    checkEqual(one?.challenge.count, 43, "the challenge is 43 base64url characters")

    // The Mac's name: folded, no control or bidi characters, at most 40 characters, never empty.
    checkEqual(SkyStudioConnectFlow.deviceName("  Lu's\u{202E} MacBook\n\tPro \u{2066}"), "Lu's MacBook Pro", "the name is trimmed and folded, bidi dropped")
    checkEqual(SkyStudioConnectFlow.deviceName("\u{0007}\u{200F}"), "Mac", "a name of nothing but hidden characters becomes Mac")
    checkEqual(SkyStudioConnectFlow.deviceName(nil), "Mac", "no computer name: Mac")
    checkEqual(SkyStudioConnectFlow.deviceName(String(repeating: "x", count: 70)).count, 40, "at most 40 characters")
    let emoji = SkyStudioConnectFlow.deviceName(String(repeating: "👩‍💻", count: 20))
    check(emoji.unicodeScalars.count <= 40 && !emoji.isEmpty, "at most 40 code points too (\(emoji.unicodeScalars.count))")
    checkEqual(SkyStudioConnectFlow.app(bundleIdentifier: "com.srtflow.SrtFlow"), "release", "the release says release")
    checkEqual(SkyStudioConnectFlow.app(bundleIdentifier: "com.srtflow.SrtFlow.beta"), "beta", "SkyCut Beta says beta")
    checkEqual(SkyStudioConnectFlow.displayCode("482913"), "482 913", "the code is shown as 482 913")
    check(SkyStudioConnectFlow.isUserCode("482913") && !SkyStudioConnectFlow.isUserCode("48291a") && !SkyStudioConnectFlow.isUserCode("12"),
          "a code is digits only")
    checkEqual(SkyStudioConnectFlow.minutes(600), 10, "600 s is 10 minutes")

    // The only address SkyCut opens: the API's own origin + /app/skycut/connect#<id>, exactly.
    let production = SkyStudioAPI.productionBase
    let good = "https://skystudioai.com/app/skycut/connect#\(connectRequestID)"
    checkEqual(SkyStudioConnectFlow.verificationURL(good, requestID: connectRequestID, base: production)?.absoluteString, good,
               "the exact address for this request opens")
    let refused = [
        "https://skystudioai.com/app/skycut/connect#" + String(repeating: "Z", count: 43),       // another id
        "http://skystudioai.com/app/skycut/connect#\(connectRequestID)",                         // http
        "https://skystudioai.com.evil.example/app/skycut/connect#\(connectRequestID)",            // another host
        "https://user@skystudioai.com/app/skycut/connect#\(connectRequestID)",                    // user info
        "https://skystudioai.com:8443/app/skycut/connect#\(connectRequestID)",                    // a port
        "https://skystudioai.com/app/skycut/connect/x#\(connectRequestID)",                       // another path
        "https://skystudioai.com/app/skycut/connect?x=1#\(connectRequestID)",                     // a query
        "javascript:alert(1)//#\(connectRequestID)",
        "http://127.0.0.1/app/skycut/connect#\(connectRequestID)"                                 // loopback with the production API
    ]
    for address in refused {
        check(SkyStudioConnectFlow.verificationURL(address, requestID: connectRequestID, base: production) == nil, "never opened: \(address)")
    }
    checkEqual(SkyStudioConnectFlow.verificationURL("http://127.0.0.1:9/app/skycut/connect#\(connectRequestID)", requestID: connectRequestID,
                                                    base: connectBase)?.absoluteString,
               "http://127.0.0.1:9/app/skycut/connect#\(connectRequestID)", "a loopback address only with a loopback API (same port)")
    check(SkyStudioConnectFlow.verificationURL("http://127.0.0.1:10/app/skycut/connect#\(connectRequestID)", requestID: connectRequestID,
                                               base: connectBase) == nil, "another loopback port is refused")
    check(SkyStudioConnectFlow.expectedVerificationURL(requestID: "abc#def/ghi" + String(repeating: "x", count: 20), base: production) == nil,
          "a request id that could change the address is refused")
    check(SkyStudioConnectFlow.expectedVerificationURL(requestID: connectRequestID, base: URL(string: "http://skystudioai.com/api")!) == nil,
          "a plain http API that is not loopback opens nothing")

    // How long a wait goes on and how fast it polls.
    var wait = SkyStudioConnectWait(started: moment(), expiresIn: 600, interval: 2)
    check(!wait.givesUp(at: moment(720)) && wait.givesUp(at: moment(720.5)), "the wait gives up after the deadline + 2 minutes")
    wait.pending(interval: 2, expiresIn: 500, now: moment(300))
    check(!wait.givesUp(at: moment(920)) && wait.givesUp(at: moment(920.5)), "a later deadline (Allow) is followed")
    wait.pending(interval: 2, expiresIn: 10, now: moment(310))
    check(!wait.givesUp(at: moment(920)), "a deadline never moves back")
    wait.slowDown(nil)
    checkEqual(wait.interval, 4, "slow_down adds 2 s")
    for _ in 0..<5 { wait.slowDown(nil) }
    checkEqual(wait.interval, 10, "at most 10 s")
    wait.failed(); wait.failed()
    check(!wait.offline, "two polls without an answer are not offline yet")
    wait.failed()
    check(wait.offline, "three in a row are")
    wait.pending(interval: nil, expiresIn: nil, now: moment(400))
    check(!wait.offline, "an answer clears it")

    runConnectOutcomeChecks()

    let mark = SkyStudioConnectFlow.keyMark(connectKey)
    check(mark.count == 64 && !mark.contains("CCCC") && mark != connectKey, "the confirmed mark is a SHA-256, never the key")
    checkEqual(KeychainSecret.origin(from: KeychainSecret.attribute(.connect)), .connect, "the origin round-trips: connect")
    checkEqual(KeychainSecret.origin(from: KeychainSecret.attribute(.paste)), .paste, "the origin round-trips: paste")
    checkEqual(KeychainSecret.origin(from: nil), .paste, "an item without an origin is a paste")
    checkEqual(KeychainSecret.origin(from: Data(#"{"origin":"web","v":1}"#.utf8)), .paste, "an unknown origin is a paste")
    checkEqual(String(data: KeychainSecret.attribute(.connect), encoding: .utf8), #"{"origin":"connect","v":1}"#, "the origin as stored")
}

private func runConnectOutcomeChecks() {
    let start = SkyStudioConnectFlow.startOutcome
    checkEqual(start(connectServerError(401, "invalid_key")), .unavailable, "an old Sky Studio (401 invalid_key) offers paste")
    checkEqual(start(connectServerError(404, "not_found")), .unavailable, "an old Sky Studio (404) offers paste")
    checkEqual(start(SkyStudioFailure.badAnswer(status: 404)), .unavailable, "an old Sky Studio's 404 page offers paste")
    checkEqual(start(connectServerError(401, "unauthorized")), .didNotFinish, "another 401 is not an old server")
    checkEqual(start(connectServerError(429, "too_many_attempts", ["retry_after": 90])), .tooManyTries(minutes: 2), "429: minutes, rounded up")
    checkEqual(start(SkyStudioFailure.network("offline")), .offline, "no connection at start")
    checkEqual(start(connectServerError(500, "internal")), .didNotFinish, "a server error at start")
    if case .updateRequired(let message, _) = start(connectServerError(426, "upgrade_required")) {
        check(message.contains("upgrade_required"), "426 keeps Sky Studio's message")
    } else { check(false, "426 asks for a newer SkyCut") }

    let poll = SkyStudioConnectFlow.poll
    checkEqual(poll(connectServerError(403, "connect_denied")), .ended(.denied, cancel: false), "Deny")
    checkEqual(poll(connectServerError(403, "connect_locked")), .ended(.locked, cancel: false), "5 wrong codes")
    checkEqual(poll(connectServerError(409, "connect_used")), .ended(.didNotFinish, cancel: true), "a lost answer: cancel revokes the key")
    checkEqual(poll(connectServerError(409, "too_many_keys", ["limit": 10])), .ended(.tooManyKeys(10), cancel: false), "the key limit")
    checkEqual(poll(connectServerError(410, "connect_expired")), .ended(.expired, cancel: false), "expired")
    checkEqual(poll(connectServerError(410, "connect_cancelled")), .ended(.didNotFinish, cancel: false), "cancelled elsewhere")
    checkEqual(poll(connectServerError(404, "not_found")), .ended(.didNotFinish, cancel: false), "an unknown request")
    checkEqual(poll(connectServerError(429, "slow_down", ["interval": 5])), .slowDown(interval: 5), "slow_down")
    checkEqual(poll(SkyStudioFailure.network("offline")), .unreachable, "no connection: keep trying")
    checkEqual(poll(connectServerError(503, "unavailable")), .unreachable, "Sky Studio's own error: keep trying")
    checkEqual(poll(SkyStudioFailure.badAnswer(status: 307)), .ended(.didNotFinish, cancel: true), "a redirect ends it (and cancels)")

    let confirm = SkyStudioConnectFlow.confirm
    checkEqual(confirm(connectServerError(401, "invalid_key")), .dead, "confirm 401: the key is revoked")
    checkEqual(confirm(connectServerError(410, "connect_expired")), .dead, "confirm 410: the key is revoked")
    checkEqual(confirm(connectServerError(409, "not_connect_key")), .confirmed, "a web key works, it just has no Connect record")
    checkEqual(confirm(connectServerError(503, "unavailable")), .unreachable, "confirm 503: ask again")
    checkEqual(confirm(SkyStudioFailure.network("offline")), .unreachable, "confirm offline: ask again")
    checkEqual(confirm(connectServerError(400, "invalid_request")), .refused, "another refusal")

    let revoke = SkyStudioConnectFlow.revoke
    checkEqual(revoke(connectServerError(409, "not_connect_key")), .notConnectKey, "revoke of a web key")
    checkEqual(revoke(connectServerError(401, "invalid_key")), .alreadyRevoked, "revoke of a revoked key")
    checkEqual(revoke(SkyStudioFailure.network("offline")), .unreachable, "revoke offline")
    checkEqual(revoke(connectServerError(500, "internal")), .unreachable, "revoke on a server error")

    checkEqual(SkyStudioDisconnectNote(origin: .connect, revoke: .revoked, removeRefused: nil), nil, "Connect key revoked and removed: nothing to say")
    checkEqual(SkyStudioDisconnectNote(origin: .connect, revoke: .alreadyRevoked, removeRefused: nil), nil, "already revoked: nothing to say")
    checkEqual(SkyStudioDisconnectNote(origin: .connect, revoke: .unreachable, removeRefused: nil), .stillActiveThere, "offline: still active there")
    checkEqual(SkyStudioDisconnectNote(origin: .connect, revoke: .notConnectKey, removeRefused: nil), .stillWorksInSkyStudio, "a web key: still works")
    checkEqual(SkyStudioDisconnectNote(origin: .paste, revoke: nil, removeRefused: nil), .stillWorksInSkyStudio, "a pasted key: still works")
    checkEqual(SkyStudioDisconnectNote(origin: .connect, revoke: .revoked, removeRefused: -25244), .removeRefused(-25244), "the keychain refused")
}

func runConnectAPIChecks() async {
    let api = connectAPI()
    SkyStudioStub.reset { seen in
        guard seen.url.hasSuffix("/connect/start") else { return .http(404, "{}") }
        return .http(201, #"{"request_id": "\#(connectRequestID)", "user_code": "482913", "verification_url": "x", "expires_in": 600, "interval": 2}"#)
    }
    let started = try? await api.connectStart(challenge: "C" + String(repeating: "h", count: 42), installProof: "I" + String(repeating: "p", count: 42),
                                              deviceName: "Lu's MacBook Pro", app: "release")
    checkEqual(started, SkyStudioConnectStart(requestID: connectRequestID, userCode: "482913", verificationURL: "x", expiresIn: 600, interval: 2),
               "connect/start's answer")
    if let sent = SkyStudioStub.log.first {
        checkEqual(sent.method, "POST", "start is a POST")
        checkEqual(sent.url, connectBase.absoluteString + "/connect/start", "start's address")
        check(sent.headers["Authorization"] == nil, "start sends no key")
        checkEqual(sent.headers["X-SkyCut-Machine"], connectMachine, "start carries the machine")
        checkEqual(sent.headers["X-SkyCut-Version"], "0.18.90", "start carries the plain version")
        checkEqual(sent.timeout, 10, "Connect requests wait at most 10 s")
        let body = connectJSON(sent.body)
        checkEqual(body["code_challenge_method"] as? String, "S256", "S256 only")
        checkEqual(body["device_name"] as? String, "Lu's MacBook Pro", "the Mac's name")
        checkEqual(body["app"] as? String, "release", "the app")
        check((body["install_proof"] as? String)?.hasPrefix("I") == true && body["code_verifier"] == nil, "the install credential; never the verifier")
    } else { check(false, "start was sent") }
    SkyStudioStub.reset { _ in .http(201, #"{"request_id": "\#(connectRequestID)", "verification_url": "x"}"#) }
    let incomplete = await expectFailure("a start answer without a code") {
        _ = try await api.connectStart(challenge: "c", installProof: "p", deviceName: "d", app: "release")
    }
    checkEqual(incomplete, .badAnswer(status: 201), "a start answer without a code is not understood")

    SkyStudioStub.reset { seen in
        let body = connectJSON(seen.body)
        guard seen.headers["Authorization"] == nil, body["request_id"] as? String == connectRequestID,
              body["code_verifier"] as? String == connectVerifier else { return .http(400, #"{"error": {"code": "invalid_request", "message": "no"}}"#) }
        return .http(200, #"{"status": "pending", "interval": 3, "expires_in": 512}"#)
    }
    checkEqual(await api.connectPoll(requestID: connectRequestID, verifier: connectVerifier), .pending(interval: 3, expiresIn: 512),
               "poll: pending, without a key, with the id and the verifier")
    SkyStudioStub.reset { _ in .http(200, #"{"status": "approved", "key": "\#(connectKey)", "confirm_within": 600}"#) }
    checkEqual(await api.connectPoll(requestID: connectRequestID, verifier: connectVerifier), .approved(key: connectKey, confirmWithin: 600), "poll: the key")
    SkyStudioStub.reset { _ in .http(200, #"{"status": "approved", "key": "not a key"}"#) }
    checkEqual(await api.connectPoll(requestID: connectRequestID, verifier: connectVerifier), .ended(.didNotFinish, cancel: true),
               "an approved answer without a real key is treated as lost (cancel revokes it)")
    SkyStudioStub.reset { _ in .http(410, #"{"error": {"code": "connect_expired", "message": "expired"}}"#) }
    checkEqual(await api.connectPoll(requestID: connectRequestID, verifier: connectVerifier), .ended(.expired, cancel: false), "poll: 410")

    SkyStudioStub.reset { seen in
        seen.headers["Authorization"] == "Bearer \(connectKey)" && connectJSON(seen.body).isEmpty ? .http(200, #"{"confirmed": true, "revoked": 1}"#)
            : .http(401, #"{"error": {"code": "invalid_key", "message": "no"}}"#)
    }
    checkEqual(await api.connectConfirm(key: connectKey), .confirmed, "confirm sends the new key as its Bearer and an empty body")
    SkyStudioStub.reset { _ in .http(410, #"{"error": {"code": "connect_expired", "message": "too late"}}"#) }
    checkEqual(await api.connectConfirm(key: connectKey), .dead, "confirm 410")
    SkyStudioStub.reset { _ in .failure(.notConnectedToInternet) }
    checkEqual(await api.connectConfirm(key: connectKey), .unreachable, "confirm offline")

    SkyStudioStub.reset { seen in
        seen.headers["Authorization"] == nil && connectJSON(seen.body)["code_verifier"] as? String == connectVerifier
            ? .http(200, #"{"cancelled": true}"#) : .http(400, "{}")
    }
    check(await api.connectCancel(requestID: connectRequestID, verifier: connectVerifier), "cancel: no key, the verifier")

    SkyStudioStub.reset { seen in
        seen.headers["Authorization"] == "Bearer \(connectKey)" ? .http(200, #"{"revoked": true}"#) : .http(400, "{}")
    }
    checkEqual(await api.revokeConnectKey(connectKey), .revoked, "revoke sends the key itself")
    SkyStudioStub.reset { _ in .http(409, #"{"error": {"code": "not_connect_key", "message": "web key"}}"#) }
    checkEqual(await api.revokeConnectKey(connectKey), .notConnectKey, "revoke: a web key")
    SkyStudioStub.reset { _ in .http(401, #"{"error": {"code": "invalid_key", "message": "revoked"}}"#) }
    checkEqual(await api.revokeConnectKey(connectKey), .alreadyRevoked, "revoke: already revoked")

    await runConnectRedirectChecks(api)
}

/// Every Connect route refuses redirects: a 307 is the failure it is, and the address it names is never asked.
private func runConnectRedirectChecks(_ api: SkyStudioAPI) async {
    let elsewhere = "http://127.0.0.1:9/elsewhere"
    SkyStudioStub.reset { seen in seen.url.hasPrefix(elsewhere) ? .http(200, #"{"status": "approved", "key": "\#(connectKey)"}"#) : .redirect(307, elsewhere) }
    let start = await expectFailure("start redirected") { _ = try await api.connectStart(challenge: "c", installProof: "p", deviceName: "d", app: "release") }
    checkEqual(start.map { SkyStudioConnectFlow.startOutcome($0) }, .didNotFinish, "a redirected start does not connect")
    checkEqual(await api.connectPoll(requestID: connectRequestID, verifier: connectVerifier), .ended(.didNotFinish, cancel: true), "a redirected poll ends")
    checkEqual(await api.connectConfirm(key: connectKey), .refused, "a redirected confirm is not confirmed")
    check(!(await api.connectCancel(requestID: connectRequestID, verifier: connectVerifier)), "a redirected cancel did not cancel")
    checkEqual(await api.revokeConnectKey(connectKey), .unreachable, "a redirected revoke did not revoke")
    let followed = SkyStudioStub.log.filter { $0.url.hasPrefix(elsewhere) }
    check(followed.isEmpty, "no Connect route followed a redirect (the verifier and the key never went to \(elsewhere)): \(followed.count)")
    checkEqual(SkyStudioStub.log.count, 5, "five requests, none followed")
}
