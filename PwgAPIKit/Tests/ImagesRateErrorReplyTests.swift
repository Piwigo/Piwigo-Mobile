//
//  ImagesRateErrorReplyTests.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 01/01/2027.
//  Copyright © 2027 Piwigo.org. All rights reserved.
//

import XCTest
import PwgKit
@testable import PwgAPIKit

/// Piwigo returns the errors of pwg.images.rate with the corresponding HTTP status code
final class ImagesRateErrorReplyTests: XCTestCase {

    private func result(_ code: Int, _ message: String) -> Result<ImagesRateJSON, PwgKitError> {
        let json = #"{"stat":"fail","err":\#(code),"message":"\#(message)"}"#
        return JSONManager.result(ofErrorReply: Data(json.utf8), statusCode: code, expecting: ImagesRateJSON.self)
    }

    /// The user must not be logged out because a rate was refused
    func testRefusedRateIsReportedByPiwigo() {
        for (code, message) in [(403, "Forbidden or rate not in 1,2,3,4,5"), (404, "Invalid image_id or access denied")] {
            guard case .failure(let error) = result(code, message), case .pwgError(code, message) = error
            else { XCTFail("Unexpected result for error \(code)"); continue }
            XCTAssertFalse(error.requiresLogout)
        }
    }

    func testLostSessionRemainsAnHTTPError() {
        guard case .failure(let error) = result(401, "Access denied"),
              case .invalidStatusCode(statusCode: 401) = error
        else { return XCTFail("Unexpected result") }
        XCTAssertTrue(error.requiresLogout)
    }
}
