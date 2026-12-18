//
//  ImageDetailsPriorityTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 06/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import XCTest
@testable import PwgCacheKit

/**
 Checks the order in which the background task fetching image details
 processes the albums: the recently visited albums first, then their parents.
 */
final class ImageDetailsPriorityTests: XCTestCase {

    /// Album tree: 1 ⊃ 2 ⊃ 3, 4 ⊃ 5 (upperIds include the album itself)
    private let upperIdsByID: [Int32: String] = [
        1: "1", 2: "1,2", 3: "1,2,3", 4: "4", 5: "4,5"
    ]

    func testRecentAlbumsComeFirstThenTheirClosestParents() {
        XCTAssertEqual(ImageProvider.priorityAlbums(recentIDs: [3, 5], upperIdsByID: upperIdsByID),
                       [3, 5, 2, 1, 4])
    }

    func testAlbumsAreListedOnce() {
        // Album 2 is both recent and the parent of the recent album 3
        XCTAssertEqual(ImageProvider.priorityAlbums(recentIDs: [3, 2, 3], upperIdsByID: upperIdsByID),
                       [3, 2, 1])
    }

    func testAlbumsNotInCacheAreIgnored() {
        // The root album (0) and deleted albums are not in cache
        XCTAssertEqual(ImageProvider.priorityAlbums(recentIDs: [0, 9, 5], upperIdsByID: upperIdsByID),
                       [5, 4])
    }

    func testNoRecentAlbum() {
        XCTAssertEqual(ImageProvider.priorityAlbums(recentIDs: [], upperIdsByID: upperIdsByID), [])
    }
}
