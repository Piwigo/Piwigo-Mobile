//
//  AlbumParentTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 30/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import PwgKit
import XCTest
@testable import PwgCacheKit

/**
 Checks that albums are stored in the right parent album, in particular those which are only returned
 by community.categories.getList, i.e. without id_uppercat, such as the empty albums of Community users.
 */
final class AlbumParentTests: XCTestCase {

    /// Returns the parent ID stored in cache after having updated an album with the JSON data
    private func storedParentId(_ json: String) throws -> Int32 {
        let albumData = try JSONDecoder().decode(CategoryGetInfo.self, from: Data(json.utf8))
        return try storedParentId(albumData)
    }

    private func storedParentId(_ albumData: CategoryGetInfo) throws -> Int32 {
        let model = NSManagedObjectModel.managedObjectModel(forVersion: .current)
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        _ = try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        return try context.performAndWait {
            let entity = try XCTUnwrap(model.entitiesByName["Album"])
            let album = Album(entity: entity, insertInto: context)
            try album.update(with: albumData, userURIstr: "")
            return album.parentId
        }
    }

    // MARK: - pwg.categories.getList
    func testSubAlbum() throws {
        XCTAssertEqual(try storedParentId(#"{"id":32,"name":"A","id_uppercat":"41","uppercats":"4,41,32"}"#), 41)
    }

    func testRootAlbum() throws {
        XCTAssertEqual(try storedParentId(#"{"id":32,"name":"A","id_uppercat":null,"uppercats":"32"}"#), 0)
    }

    // MARK: - community.categories.getList
    func testCommunitySubAlbum() throws {
        XCTAssertEqual(try storedParentId(#"{"id":32,"name":"A","uppercats":"41,32"}"#), 41)
        XCTAssertEqual(try storedParentId(#"{"id":32,"name":"A","uppercats":"4,41,32"}"#), 41)
    }

    func testCommunityRootAlbum() throws {
        XCTAssertEqual(try storedParentId(#"{"id":32,"name":"A","uppercats":"32"}"#), 0)
        XCTAssertEqual(try storedParentId(#"{"id":32,"name":"A"}"#), 0)
    }

    // MARK: - Smart Albums
    func testSmartAlbum() throws {
        XCTAssertEqual(try storedParentId(CategoryGetInfo(withId: pwgSmartAlbum.search.rawValue)), Int32.min)
        XCTAssertEqual(try storedParentId(CategoryGetInfo(withId: pwgSmartAlbum.root.rawValue)), Int32.min)
    }
}
