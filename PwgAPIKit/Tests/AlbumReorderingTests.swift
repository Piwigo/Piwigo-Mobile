//
//  AlbumReorderingTests.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 27/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import XCTest
@testable import PwgAPIKit

final class AlbumReorderingTests: XCTestCase {

    func testAlbumsAdoptTheNewOrder() {
        XCTAssertEqual([1, 2, 3, 4].reordered(following: [4, 1, 2, 3]), [4, 1, 2, 3])
        XCTAssertEqual([1, 2, 3].reordered(following: [1, 2, 3]), [1, 2, 3])
    }

    /// The server rejects a list in which a private album hidden from the admin is missing
    func testHiddenAlbumsKeepTheirPosition() {
        XCTAssertEqual([1, 90, 2, 3, 91].reordered(following: [3, 2, 1]), [3, 90, 2, 1, 91])
    }

    func testAlbumsDeletedInTheMeantimeAreIgnored() {
        XCTAssertEqual([1, 3].reordered(following: [3, 2, 1]), [3, 1])
    }

    func testDuplicatesAreIgnored() {
        XCTAssertEqual([1, 2, 3].reordered(following: [3, 3, 1]), [3, 2, 1])
        XCTAssertEqual([Int]().reordered(following: [1]), [])
    }

    func testPwgCategoriesGetAdminListDecoding() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: pwgCategoriesGetAdminList, withExtension: "json"))
        let result = try JSONDecoder().decode(CategoriesGetAdminListJSON.self, from: Data(contentsOf: url))
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.data.map(\.id.int32Value), [11, 41, 32])
        XCTAssertEqual(result.data.map(\.parentId), [0, 11, 41])
    }

    func testPwgCategoriesSetRankDecoding() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: pwgCategoriesSetRank, withExtension: "json"))
        let result = try JSONDecoder().decode(CategoriesSetRankJSON.self, from: Data(contentsOf: url))
        XCTAssertTrue(result.success)
    }
}
