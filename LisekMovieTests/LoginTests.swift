import XCTest
@testable import LisekMovie

final class LoginTests: XCTestCase {
    func testTheWaitIsCountedDown() {
        let now = Date(timeIntervalSince1970: 1000)
        let problem = UserMessage(ApiError(status: 429, code: "too_many_attempts", retryAfter: 65), now: now)
        XCTAssertEqual(problem.secondsLeft(at: now), 65)
        XCTAssertTrue(problem.text(at: now)?.isEmpty == false)
        XCTAssertEqual(problem.secondsLeft(at: now.addingTimeInterval(64.2)), 1)
        XCTAssertEqual(problem.secondsLeft(at: now.addingTimeInterval(70)), 0)
        XCTAssertNil(problem.text(at: now.addingTimeInterval(70)))
        // Without a time from the server the message stays and nothing is blocked.
        let unknown = UserMessage(ApiError(status: 429, code: "too_many_attempts"), now: now)
        XCTAssertEqual(unknown.secondsLeft(at: now), 0)
        XCTAssertNotNil(unknown.text(at: now))
    }

    func testATemporaryPasswordIsNamed() {
        let refused = ApiError(status: 403, code: "password_change_required")
        XCTAssertEqual(refused.userMessage, L.t("password_change_required"))
    }

    func testDeviceCode() async throws {
        var answers = [
            (400, #"{"error_code":"authorization_pending"}"#),
            (400, #"{"error_code":"slow_down"}"#),
            (400, #"{"error_code":"access_denied"}"#),
            (400, #"{"error_code":"expired_token"}"#),
            (200, #"{"token":"t","refresh_token":"r","expires_in":3600,"user":{"username":"ola"}}"#),
        ]
        let api = StubServer.client { call in
            if call.path == "/api/auth/device/start" {
                return (200, #"{"device_code":"secret","user_code":"ACDE-FGHJ","verification_uri":"x","expires_in":600,"interval":5}"#)
            }
            return answers.removeFirst()
        }
        let start = try await api.startDeviceCode(StubServer.base)
        XCTAssertEqual(start, DeviceCodeStart(deviceCode: "secret", userCode: "ACDE-FGHJ", interval: 5))
        var seen: [String] = []
        for _ in 0..<5 {
            switch try await api.pollDeviceCode(StubServer.base, start.deviceCode) {
            case .pending: seen.append("pending")
            case .slowDown: seen.append("slow")
            case .denied: seen.append("denied")
            case .expired: seen.append("expired")
            case .approved(let login): seen.append(login.refreshToken ?? "")
            }
        }
        XCTAssertEqual(seen, ["pending", "slow", "denied", "expired", "r"])
        let poll = try XCTUnwrap(StubServer.calls.last)
        XCTAssertTrue(poll.body.contains(#""refresh":true"#) && poll.body.contains(#""device_code":"secret""#), poll.body)
        XCTAssertNil(poll.token)
    }

    func testRestrictedSessionChangesItsPassword() async throws {
        let api = StubServer.client { _ in (200, #"{"token":"t2","user":{"username":"ola"}}"#) }
        var restricted = try XCTUnwrap(api.session)
        restricted.token = "limited"
        _ = try await api.changePassword(current: nil, new: "nowe-haslo", restricted: restricted)
        let call = try XCTUnwrap(StubServer.calls.first)
        XCTAssertEqual(call.method, "POST")
        XCTAssertEqual(call.path, "/api/auth/password")
        XCTAssertEqual(call.token, "limited")
        XCTAssertEqual(call.body, #"{"new_password":"nowe-haslo"}"#)
        XCTAssertEqual(api.session?.token, "old")
    }
}
