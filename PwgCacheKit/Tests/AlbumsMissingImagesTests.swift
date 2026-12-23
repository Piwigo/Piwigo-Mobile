//
//  AlbumsMissingImagesTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 06/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import XCTest
@testable import PwgCacheKit

/**
 Checks how the background image listing task selects, sorts and groups the albums
 whose images are not all in cache.
 */
final class AlbumsMissingImagesTests: XCTestCase {

    private typealias CachedAlbum = (pwgID: Int32, nbImages: Int64, nbCachedImages: Int, upperIds: String, globalRank: String)

    private func ids(_ albums: [(pwgID: Int32, nbImages: Int64)]) -> [Int32] {
        albums.map(\.pwgID)
    }

    // MARK: - Selection

    func testSelectsAlbumsWhoseImagesAreNotAllInCache() {
        let albums: [CachedAlbum] = [
            (1, 10, 0, "1", "1"),       // never listed
            (2, 10, 4, "2", "2"),       // images linked when listing other albums
            (3, 10, 9, "3", "3"),       // a single image is missing
            (4, 10, 10, "4", "4"),      // listed
            (5, 1, 0, "5", "5"),        // a single image, never listed
            (6, 1, 1, "6", "6"),        // a single image, listed
            (7, 10, 11, "7", "7"),      // more images than expected, e.g. removed on the server
        ]
        XCTAssertEqual(ids(AlbumProvider.albumsMissingImages(albums, recentBranches: [])), [1, 2, 3, 5])
    }

    func testSortsAlbumsInTheOrderOfTheAlbumTree() {
        let albums: [CachedAlbum] = [
            (3, 5, 0, "1,3", "1.10"),
            (2, 5, 0, "1,2", "1.2"),
            (1, 5, 0, "1", "1"),
            (4, 5, 0, "4", "2"),
        ]
        XCTAssertEqual(ids(AlbumProvider.albumsMissingImages(albums, recentBranches: [])), [1, 2, 3, 4],
                       "Ranks should be compared numerically: 1.2 comes before 1.10")
    }

    func testListsTheBranchesOfRecentlyVisitedAlbumsFirst() {
        let albums: [CachedAlbum] = [
            (1, 5, 0, "1", "1"),
            (2, 5, 0, "2", "2"),
            (3, 5, 0, "2,3", "2.1"),
            (4, 5, 0, "4", "3"),
        ]
        // Album 3 was visited recently: its branch contains albums 2 and 3
        XCTAssertEqual(ids(AlbumProvider.albumsMissingImages(albums, recentBranches: [2, 3])), [2, 3, 1, 4])
    }

    // MARK: - Batches

    func testGroupsConsecutiveAlbumsFillingAPage() {
        let albums: [(pwgID: Int32, nbImages: Int64)] = [(1, 200), (2, 300), (3, 100), (4, 450), (5, 50)]
        XCTAssertEqual(AlbumProvider.batches(of: albums, maxImages: 500), [[1, 2], [3], [4, 5]])
    }

    func testListsALargeAlbumAloneAndGroupsTheSmallAlbumsAroundIt() {
        let albums: [(pwgID: Int32, nbImages: Int64)] = [(1, 100), (2, 1_200), (3, 100)]
        XCTAssertEqual(AlbumProvider.batches(of: albums, maxImages: 500), [[2], [1, 3]])
    }

    func testListsEachLargeAlbumAlone() {
        let albums: [(pwgID: Int32, nbImages: Int64)] = [(1, 300), (2, 600), (3, 150), (4, 501), (5, 100), (6, 500)]
        XCTAssertEqual(AlbumProvider.batches(of: albums, maxImages: 500), [[2], [4], [1, 3], [5], [6]])
    }

    func testNoAlbumNoBatch() {
        XCTAssertEqual(AlbumProvider.batches(of: [], maxImages: 500), [])
    }
}
