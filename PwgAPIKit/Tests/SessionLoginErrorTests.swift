//
//  SessionLoginErrorTests.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 02/01/2027.
//  © 2027 Pigolabs
//

import XCTest
import PwgKit
@testable import PwgAPIKit

/// The password is deleted from the Keychain when the server refuses it, and only then.
final class SessionLoginErrorTests: XCTestCase {

    func testReplyToWrongPasswordIsARefusal() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "\(pwgSessionLogin)2", withExtension: "json"))
        let reply = try Data(contentsOf: url)
        XCTAssertThrowsError(try JSONDecoder().decode(SessionLoginJSON.self, from: reply)) { error in
            guard case let DecodingError.dataCorrupted(context) = error,
                  let pwgError = context.underlyingError as? PwgKitError
            else { return XCTFail("Unexpected error: \(error)") }
            XCTAssertTrue(pwgError.refusedCredentials)
        }
        XCTAssertTrue(PwgKitError.invalidCredentials.refusedCredentials)
    }

    func testOtherErrorsAreNotRefusals() {
        let codes: [URLError.Code] = [.networkConnectionLost, .timedOut, .notConnectedToInternet,
                                      .cannotConnectToHost, .cancelled, .serverCertificateUntrusted]
        var errors = codes.map { PwgKitError.requestFailed(innerError: URLError($0)) }
        errors += [401, 403, 500, 503].map { PwgKitError.invalidStatusCode(statusCode: $0) }
        errors += [.invalidResponse, .emptyJSONobject, .unexpectedError,
                   .pwgError(code: 405, msg: "This method requires HTTP POST")]
        for error in errors {
            XCTAssertFalse(error.refusedCredentials, "\(error)")
        }
    }
}
