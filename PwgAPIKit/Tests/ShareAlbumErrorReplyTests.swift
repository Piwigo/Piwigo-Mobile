//
//  ShareAlbumErrorReplyTests.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 29/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import XCTest
import PwgKit
@testable import PwgAPIKit

/// The ShareAlbum plugin returns its errors with the corresponding HTTP status code
final class ShareAlbumErrorReplyTests: XCTestCase {

    private func result<T: Decodable>(_ code: Int, _ message: String, expecting type: T.Type) -> Result<T, PwgKitError> {
        let json = #"{"stat":"fail","err":\#(code),"message":"\#(message)"}"#
        return JSONManager.result(ofErrorReply: Data(json.utf8), statusCode: code, expecting: type)
    }

    func testAlbumNotSharedIsNotAnError() throws {
        XCTAssertFalse(try result(404, "Album is not shared", expecting: ShareAlbumGetInfoJSON.self).get().isShared)
        XCTAssertFalse(try result(404, "Album is not shared", expecting: ShareAlbumRenewJSON.self).get().isShared)
        XCTAssertTrue(try result(404, "Album is not shared", expecting: ShareAlbumCancelJSON.self).get().success)
    }

    func testAlbumAlreadySharedIsNotAnError() throws {
        XCTAssertTrue(try result(409, "Album is already shared", expecting: ShareAlbumCreateJSON.self).get().isAlreadyShared)
    }

    /// The user is not allowed to share albums, but remains logged in
    func testForbiddenUserIsReportedByPiwigo() {
        guard case .failure(let error) = result(403, "Access denied", expecting: ShareAlbumGetListJSON.self),
              case .pwgError(kShareAlbumForbiddenError, "Access denied") = error
        else { return XCTFail("Unexpected result") }
        XCTAssertFalse(error.requiresLogout)
    }

    func testMessageOfPiwigoIsReturned() {
        guard case .failure(.pwgError(400, "Only private albums can be shared")) =
                result(400, "Only private albums can be shared", expecting: ShareAlbumCreateJSON.self)
        else { return XCTFail("Unexpected result") }
    }

    func testLostSessionRemainsAnHTTPError() {
        guard case .failure(let error) = result(401, "Access denied", expecting: ShareAlbumGetListJSON.self),
              case .invalidStatusCode(statusCode: 401) = error
        else { return XCTFail("Unexpected result") }
        XCTAssertTrue(error.requiresLogout)
    }

    func testRepliesNotReturnedByPiwigoRemainHTTPErrors() {
        for reply in ["<html><body>Not Found</body></html>", "{}", "", #"{"stat":"ok"}"#, #"{"stat":"fail"}"#] {
            guard case .failure(.invalidStatusCode(statusCode: 404)) =
                    JSONManager.result(ofErrorReply: Data(reply.utf8), statusCode: 404, expecting: ShareAlbumCancelJSON.self)
            else { XCTFail("Unexpected result for reply \(reply)"); continue }
        }
    }
}
