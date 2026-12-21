import XCTest
@testable import MyLibrary

final class AccountLoginMethodTests: XCTestCase {
    func testPasswordCannotReplaceTheLastEmailLogin() throws {
        let identities = try decode(email: "reader@example.org", apple: false)
        XCTAssertFalse(identities.canUnbind(.email))
    }

    func testPasswordCannotReplaceTheLastAppleLogin() throws {
        let identities = try decode(email: nil, apple: true)
        XCTAssertFalse(identities.canUnbind(.apple))
    }

    func testBothBoundMethodsAllowUnbindingEitherOne() throws {
        let identities = try decode(email: "reader@example.org", apple: true)
        XCTAssertTrue(identities.canUnbind(.email))
        XCTAssertTrue(identities.canUnbind(.apple))
    }

    func testPasswordCapabilityRequiresExplicitServerSupport() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let old = Data(#"{"email":true,"apple":true}"#.utf8)
        XCTAssertNil(try decoder.decode(LoginCapabilities.self, from: old).emailPassword)
        let new = Data(#"{"email":false,"apple":true,"email_password":true}"#.utf8)
        XCTAssertEqual(try decoder.decode(LoginCapabilities.self, from: new).emailPassword, true)
    }

    func testEmailProofSendsOnlyFieldsForChosenAction() {
        let email = "reader@example.org"
        let password = "  a test phrase  "
        let code = "test-code"
        func fields(_ action: EmailAction) -> [String: String] {
            action.proof(email: email, password: password, code: code, expectedUsername: "reader")
        }
        XCTAssertEqual(fields(.password), ["email": email, "password": password, "expected_username": "reader"])
        XCTAssertEqual(fields(.code), ["email": email, "code": code, "expected_username": "reader"])
        XCTAssertEqual(fields(.register), ["email": email, "password": password, "code": code])
        XCTAssertEqual(fields(.reset), ["email": email, "password": password, "code": code, "expected_username": "reader"])
        XCTAssertTrue(LoginView.Purpose.managePassword(email).isReauthentication)
        XCTAssertEqual(LoginView.Purpose.managePassword(email).boundEmail, email)
    }

    func testPasswordConfirmationMatchesExactTextAndServerLengthUnits() {
        for action in [EmailAction.register, .reset] {
            XCTAssertNotNil(action.passwordIssue("short", confirmation: "short"))
            XCTAssertNotNil(action.passwordIssue("test-text ", confirmation: "test-text"))
            XCTAssertNotNil(action.passwordIssue("test-café", confirmation: "test-cafe\u{301}"))
            XCTAssertNil(action.passwordIssue("test-书架 ", confirmation: "test-书架 "))
            let long = String(repeating: "文", count: 129)
            XCTAssertNotNil(action.passwordIssue(long, confirmation: long))
        }
    }

    private func decode(email: String?, apple: Bool) throws -> AccountIdentities {
        let payload: [String: Any] = [
            "email": email.map { $0 as Any } ?? NSNull(), "apple": apple,
            "recently_verified": true, "has_password": true,
        ]
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(AccountIdentities.self, from: JSONSerialization.data(withJSONObject: payload))
    }
}
