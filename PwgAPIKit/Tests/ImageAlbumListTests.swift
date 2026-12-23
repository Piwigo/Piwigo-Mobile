//
//  ImageAlbumListTests.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 23/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import XCTest
@testable import PwgAPIKit

final class ImageAlbumListTests: XCTestCase {

    /// A comma would be understood by the server as "album 12, rank 15"
    func testAlbumsAreSeparatedBySemicolons() {
        XCTAssertEqual(JSONManager.albumList(from: [15, 4, 12], removing: 4, adding: nil), "12;15")
    }

    func testMoveReplacesTheAlbumAndKeepsTheOthers() {
        XCTAssertEqual(JSONManager.albumList(from: [4, 12], removing: 4, adding: 20), "12;20")
        XCTAssertEqual(JSONManager.albumList(from: [4, 20], removing: 4, adding: 20), "20")
    }

    func testSmartAlbumsAreNotSent() {
        XCTAssertEqual(JSONManager.albumList(from: [-5, 12], removing: -5, adding: 20), "12;20")
    }

    /// An empty list would make the server dissociate the image from all its albums
    func testImageIsNeverLeftWithoutAlbum() {
        XCTAssertNil(JSONManager.albumList(from: [4], removing: 4, adding: nil))
        XCTAssertNil(JSONManager.albumList(from: [], removing: 4, adding: nil))
    }
}
