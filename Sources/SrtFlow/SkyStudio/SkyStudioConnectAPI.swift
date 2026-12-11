import Foundation
import SrtFlowMCPKit

// MARK: - Connect's routes on Sky Studio: connect/start, connect/poll, connect/confirm, connect/cancel, key/revoke
//
// What this owns (the contract: CONNECT0 Revision 2 §2.2–2.6): the five POSTs and their answers, over SkyStudioAPI.request (the
// same headers: X-SkyCut-Version, X-SkyCut-Machine; start / poll / cancel without any Authorization, confirm with the candidate as
// its Bearer and the request and verifier in its body, revoke with the committed key), **never redirected**: a 3xx comes back as
// the failure it is and is not followed, so the verifier and the key never go to another address (SkyStudioConnectRedirects).
// Each waits at most 10 s.
// Not this file: what an answer means (SkyStudioConnectFlow), the attempt (SkyStudioConnect), the address and the headers
// themselves (SkyStudioAPI).

/// connect/start's answer (201). The code goes only to this SkyCut; the address only to the browser it opens.
struct SkyStudioConnectStart: Equatable, Sendable {
    let requestID: String
    let userCode: String
    let verificationURL: String
    let expiresIn: TimeInterval
    let interval: TimeInterval
}

/// The task delegate on every Connect request: refuses each redirect, so the task ends with the 3xx answer itself.
final class SkyStudioConnectRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

extension SkyStudioAPI {
    static let connectTimeout: TimeInterval = 10

    /// `POST connect/start` (no key): the challenge, this install's credential, the Mac's name, `release` / `beta`.
    func connectStart(challenge: String, installProof: String, deviceName: String, app: String) async throws -> SkyStudioConnectStart {
        let body: JSONValue = .object([
            "code_challenge": .string(challenge), "code_challenge_method": "S256", "install_proof": .string(installProof),
            "device_name": .string(deviceName), "app": .string(app)
        ])
        let answer = try JSONValue.decode(try await connectSend("connect/start", key: nil, body: body))
        guard let id = answer["request_id"]?.stringValue, SkyStudioConnectFlow.isToken(id),
              let code = answer["user_code"]?.stringValue, SkyStudioConnectFlow.isUserCode(code),
              let address = answer["verification_url"]?.stringValue else {
            throw SkyStudioFailure.badAnswer(status: 201)
        }
        return SkyStudioConnectStart(requestID: id, userCode: code, verificationURL: address,
                                     expiresIn: answer["expires_in"]?.doubleValue ?? 600, interval: answer["interval"]?.doubleValue ?? 2)
    }

    /// `POST connect/poll` (no key): pending, the key (minted for this answer only), or the end.
    func connectPoll(requestID: String, verifier: String) async -> SkyStudioConnectPoll {
        let data: Data
        do {
            data = try await connectSend("connect/poll", key: nil, body: Self.requestBody(requestID, verifier))
        } catch let failure as SkyStudioFailure {
            return SkyStudioConnectFlow.poll(failure)
        } catch {
            return .unreachable
        }
        guard let answer = try? JSONValue.decode(data) else { return .ended(.didNotFinish, cancel: true) }
        switch answer["status"]?.stringValue {
        case "pending":
            return .pending(interval: answer["interval"]?.doubleValue, expiresIn: answer["expires_in"]?.doubleValue)
        case "approved":
            // A key that is not one (or none): treat it as lost, so cancel revokes whatever was delivered.
            guard let key = answer["key"]?.stringValue, SkyStudioKey.normalized(key) == key else { return .ended(.didNotFinish, cancel: true) }
            return .approved(key: key, confirmWithin: answer["confirm_within"]?.doubleValue ?? 600)
        default:
            return .ended(.didNotFinish, cancel: true)
        }
    }

    /// `POST connect/confirm`, Bearer = the candidate, the request and its verifier in the body (the version gate applies): Sky
    /// Studio makes the candidate the account's active key and revokes this install's older Connect keys; a repeat answers the
    /// committed result (`repeat`) and never replaces again.
    /// Only a contract answer is definite: a 2xx promotes only with `confirmed: true` in its body; any other body (a gateway's page,
    /// a cut answer) is no answer: the candidate is kept and asked again (Codex on PR #604, finding 4).
    func connectConfirm(key: String, requestID: String, verifier: String) async -> SkyStudioConnectConfirm {
        do {
            let data = try await connectSend("connect/confirm", key: key, body: Self.requestBody(requestID, verifier))
            return (try? JSONValue.decode(data))?["confirmed"]?.boolValue == true ? .confirmed : .retry(after: nil)
        } catch let failure as SkyStudioFailure {
            return SkyStudioConnectFlow.confirm(failure)
        } catch {
            return .retry(after: nil)
        }
    }

    /// `POST connect/cancel` (no key, no version gate): ends the request and discards a candidate it delivered; too late once
    /// confirmed (`status: "confirmed"`: SkyCut promotes, or for Disconnect revokes that key).
    @discardableResult
    /// `candidate`: the candidate key when SkyCut holds one (its own Bearer, so Sky Studio can tell its real state even after the
    /// request was purged: Sky Studio #293 round 2); nil before the poll delivered one. Never the daily key.
    func connectCancel(requestID: String, verifier: String, candidate: String?) async -> SkyStudioConnectCancel {
        let data: Data
        do {
            data = try await connectSend("connect/cancel", key: candidate, body: Self.requestBody(requestID, verifier))
        } catch let failure as SkyStudioFailure {
            return SkyStudioConnectFlow.cancel(failure)
        } catch {
            return .unreachable(after: nil)
        }
        return SkyStudioConnectFlow.cancel(answer: try? JSONValue.decode(data))
    }

    /// `POST key/revoke` with the committed key itself (no version gate): Sky Studio revokes that key only, and only if Connect made
    /// it (`already` when a race revoked it first: done either way).
    func revokeConnectKey(_ key: String) async -> SkyStudioConnectRevoke {
        do {
            let data = try await connectSend("key/revoke", key: key, body: .object([:]))
            // Revoked only when Sky Studio says so (`revoked: true`, `already` too); any other 2xx body is no answer.
            return (try? JSONValue.decode(data))?["revoked"]?.boolValue == true ? .revoked : .unreachable
        } catch let failure as SkyStudioFailure {
            return SkyStudioConnectFlow.revoke(failure)
        } catch {
            return .unreachable
        }
    }

    private static func requestBody(_ requestID: String, _ verifier: String) -> JSONValue {
        .object(["request_id": .string(requestID), "code_verifier": .string(verifier)])
    }

    /// One Connect POST: SkyStudioAPI.request's headers, 10 s, redirects refused (a 3xx is a failure); a 2xx's body.
    private func connectSend(_ path: String, key: String?, body: JSONValue) async throws -> Data {
        var post = request(path, key: key, method: "POST", body: try body.encodedData())
        post.timeoutInterval = Self.connectTimeout
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: post, delegate: SkyStudioConnectRedirects())
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw SkyStudioFailure.network(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Self.failure(status: status, data: data) }
        return data
    }
}
