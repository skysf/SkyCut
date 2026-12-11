import Foundation
import SrtFlowMCPKit

// MARK: - Connect's routes on Sky Studio: connect/start, connect/poll, connect/confirm, connect/cancel, key/revoke
//
// What this owns (the contract: CONNECT0 Revision 1 §2.2–2.6): the five POSTs and their answers, over SkyStudioAPI.request (the
// same headers: X-SkyCut-Version, X-SkyCut-Machine; start / poll / cancel without any Authorization, confirm / revoke with the key
// they are about), **never redirected**: a 3xx comes back as the failure it is and is not followed, so the verifier and the key
// never go to another address (SkyStudioConnectRedirects). Each waits at most 10 s.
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

    /// `POST connect/confirm` with the delivered key itself (no version gate): Sky Studio confirms it and revokes this install's
    /// older Connect keys. Idempotent.
    func connectConfirm(key: String) async -> SkyStudioConnectConfirm {
        do {
            _ = try await connectSend("connect/confirm", key: key, body: .object([:]))
            return .confirmed
        } catch let failure as SkyStudioFailure {
            return SkyStudioConnectFlow.confirm(failure)
        } catch {
            return .unreachable
        }
    }

    /// `POST connect/cancel` (no key): the request ends; a key it delivered and nobody confirmed is revoked. True when it was
    /// cancelled now; false when it had already ended or Sky Studio could not be reached (nothing for the user either way).
    @discardableResult
    func connectCancel(requestID: String, verifier: String) async -> Bool {
        guard let data = try? await connectSend("connect/cancel", key: nil, body: Self.requestBody(requestID, verifier)) else { return false }
        return (try? JSONValue.decode(data))?["cancelled"]?.boolValue == true
    }

    /// `POST key/revoke` with the key itself (no version gate): Sky Studio revokes that key only, and only if Connect made it.
    func revokeConnectKey(_ key: String) async -> SkyStudioConnectRevoke {
        do {
            _ = try await connectSend("key/revoke", key: key, body: .object([:]))
            return .revoked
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
