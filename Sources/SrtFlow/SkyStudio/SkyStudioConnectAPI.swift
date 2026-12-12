import Foundation
import SrtFlowMCPKit

// MARK: - Connect's routes on Sky Studio: connect/start, connect/poll, connect/confirm, connect/cancel, key/revoke
//
// What this owns (the contract: CONNECT0 Revision 2 §2.2–2.6): the five POSTs and their answers, over SkyStudioAPI.request (the
// same headers: X-SkyCut-Version, X-SkyCut-Machine; start / poll / cancel without any Authorization, confirm with the candidate as
// its Bearer and the request and verifier in its body, revoke with the committed key), **never redirected**: a 3xx comes back as
// itself and is not followed, so the verifier and the key never go to another address (SkyStudioConnectRedirects). Each waits at
// most 10 s. Every reply goes as it came (status and body) to the route's answer matrix.
// Not this file: what an answer means (SkyStudioConnectMatrix, SkyStudioConnectFlow.startOutcome), the attempt
// (SkyStudioConnect), the address and the headers themselves (SkyStudioAPI).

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

    /// `POST connect/poll` (no key): pending, the key (minted for this answer only), or the end (SkyStudioConnectMatrix.poll).
    func connectPoll(requestID: String, verifier: String) async -> SkyStudioConnectPoll {
        let reply = await connectReply("connect/poll", key: nil, body: Self.requestBody(requestID, verifier))
        return SkyStudioConnectMatrix.poll(reply)
    }

    /// `POST connect/confirm`, Bearer = the candidate, the request and its verifier in the body (the version gate applies): Sky
    /// Studio makes the candidate the account's active key and revokes this install's older Connect keys; a repeat answers the
    /// committed result (`repeat`) and never replaces again. Only the contract's exact answers are definite
    /// (SkyStudioConnectMatrix.confirm): anything else keeps the candidate and asks again.
    func connectConfirm(key: String, requestID: String, verifier: String) async -> SkyStudioConnectConfirm {
        let reply = await connectReply("connect/confirm", key: key, body: Self.requestBody(requestID, verifier))
        return SkyStudioConnectMatrix.confirm(reply)
    }

    /// `POST connect/cancel` (no key, no version gate): ends the request and discards a candidate it delivered; too late once
    /// confirmed (`status: "confirmed"`: SkyCut promotes, or for Disconnect revokes that key). `candidate`: the candidate key when
    /// SkyCut holds one (its own Bearer, so Sky Studio can tell its real state even after the request was purged: Sky Studio #293
    /// round 2); nil before the poll delivered one. Never the daily key.
    @discardableResult
    func connectCancel(requestID: String, verifier: String, candidate: String?) async -> SkyStudioConnectCancel {
        let reply = await connectReply("connect/cancel", key: candidate, body: Self.requestBody(requestID, verifier))
        return SkyStudioConnectMatrix.cancel(reply)
    }

    /// `POST key/revoke` with the committed key itself (no version gate): Sky Studio revokes that key only, and only if Connect made
    /// it (`already` when a race revoked it first: done either way). Revoked only on the contract's exact answers.
    func revokeConnectKey(_ key: String) async -> SkyStudioConnectRevoke {
        let reply = await connectReply("key/revoke", key: key, body: .object([:]))
        return SkyStudioConnectMatrix.revoke(reply)
    }

    private static func requestBody(_ requestID: String, _ verifier: String) -> JSONValue {
        .object(["request_id": .string(requestID), "code_verifier": .string(verifier)])
    }

    /// connect/start's POST: its 201 body, or the failure.
    private func connectSend(_ path: String, key: String?, body: JSONValue) async throws -> Data {
        switch await connectReply(path, key: key, body: body) {
        case .none: throw SkyStudioFailure.network("no answer")
        case .http(201, let data): return data
        case .http(let status, let data): throw Self.failure(status: status, data: data)
        }
    }

    /// One Connect POST's reply as it came: SkyStudioAPI.request's headers, 10 s, redirects refused (a 3xx comes back as itself,
    /// never followed); no reply at all on the network's failure, a timeout or a cancelled task.
    private func connectReply(_ path: String, key: String?, body: JSONValue) async -> SkyStudioConnectReply {
        guard let encoded = try? body.encodedData() else { return .none }
        var post = request(path, key: key, method: "POST", body: encoded)
        post.timeoutInterval = Self.connectTimeout
        guard let (data, response) = try? await session.data(for: post, delegate: SkyStudioConnectRedirects()),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .none }
        return .http(status, data)
    }
}
