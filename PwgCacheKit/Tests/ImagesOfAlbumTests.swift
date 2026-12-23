//
//  ImagesOfAlbumTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 23/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import PwgKit
import XCTest
@testable import PwgCacheKit

/**
 Checks that the images of an album are those of the current account when several accounts
 of the same server are in cache: each account has its own copy of the album.
 */
final class ImagesOfAlbumTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var storeURL: URL!
    private var savedServerPath = "", savedUsername = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        savedServerPath = ServerVars.shared.serverPath
        savedUsername = ServerVars.shared.username
        ServerVars.shared.serverPath = "https://example.test"
        ServerVars.shared.username = "user"

        let model = NSManagedObjectModel.managedObjectModel(forVersion: .current)
        storeURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("\(UUID().uuidString).sqlite")
        container = NSPersistentContainer(name: "DataModel", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: storeURL)
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
    }

    override func tearDownWithError() throws {
        ServerVars.shared.serverPath = savedServerPath
        ServerVars.shared.username = savedUsername
        if let coordinator = container?.persistentStoreCoordinator {
            for store in coordinator.persistentStores { try coordinator.remove(store) }
        }
        for suffix in ["", "-shm", "-wal"] {
            try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
        }
        container = nil
        try super.tearDownWithError()
    }

    /// Inserts an object whose required attributes without default value get a placeholder
    private static func insert(_ entityName: String, into context: NSManagedObjectContext) -> NSManagedObject {
        /// Static, with the model of the context, so that the perform blocks calling it do not capture the test case
        let entity = context.persistentStoreCoordinator!.managedObjectModel.entitiesByName[entityName]!
        let object = NSManagedObject(entity: entity, insertInto: context)
        for (name, attribute) in entity.attributesByName
        where attribute.isOptional == false && attribute.defaultValue == nil {
            switch attribute.attributeType {
            case .stringAttributeType:
                object.setValue(UUID().uuidString, forKey: name)
            case .dateAttributeType:
                object.setValue(Date(timeIntervalSinceReferenceDate: 0), forKey: name)
            case .transformableAttributeType where attribute.attributeValueClassName == "NSAttributedString":
                object.setValue(NSAttributedString(string: name), forKey: name)
            default:
                break
            }
        }
        // The uuid is unique and has the same default value for all objects
        if entity.attributesByName["uuid"]?.attributeType == .stringAttributeType {
            object.setValue(UUID().uuidString, forKey: "uuid")
        } else if entity.attributesByName["uuid"]?.attributeType == .UUIDAttributeType {
            object.setValue(UUID(), forKey: "uuid")
        }
        return object
    }

    /// Stores the images 1 and 2 in the albums 10 and 11 of two accounts of the same server
    private func storeAlbumsOfTwoAccounts(in context: NSManagedObjectContext) throws {
        let server = Self.insert("Server", into: context)
        server.setValue("https://example.test", forKey: "path")
        let images = [Int64(1), 2].map { imageID in
            let image = Self.insert("Image", into: context)
            image.setValue(imageID, forKey: "pwgID")
            image.setValue(Self.insert("Sizes", into: context), forKey: "sizes")
            image.setValue(server, forKey: "server")
            return image
        }
        for username in ["user", "other"] {
            let user = Self.insert("User", into: context)
            user.setValue(username, forKey: "username")
            user.setValue(server, forKey: "server")
            for albumID in [Int32(10), 11] {
                let album = Self.insert("Album", into: context)
                album.setValue(albumID, forKey: "pwgID")
                album.setValue(user, forKey: "user")
                images.forEach { album.mutableSetValue(forKey: "images").add($0) }
            }
        }
        try context.save()
    }

    private func album(_ albumID: Int32, of username: String, in context: NSManagedObjectContext) throws -> Album {
        let request = Album.fetchRequest()
        request.predicate = NSPredicate(format: "pwgID == %d AND user.username == %@", albumID, username)
        return try XCTUnwrap(context.fetch(request).first)
    }

    private func imageIDs(ofAlbum albumID: Int32, in context: NSManagedObjectContext) throws -> [Int64] {
        let request = Image.fetchRequest()
        request.predicate = ImageProvider().albumPredicate(forAlbumWithID: albumID)
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(Image.pwgID), ascending: true)]
        return try context.fetch(request).map(\.pwgID)
    }

    /// The image leaves the album of the current account although the other account still has it in its copy
    func testRemovedImageLeavesTheAlbumOfTheCurrentAccount() throws {
        let context = container.newBackgroundContext()
        try context.performAndWait {
            try storeAlbumsOfTwoAccounts(in: context)
            XCTAssertEqual(try imageIDs(ofAlbum: 10, in: context), [1, 2])

            let album = try album(10, of: "user", in: context)
            let image = try XCTUnwrap(album.images?.first(where: { $0.pwgID == 1 }))
            album.removeFromImages(image)
            // Evaluated in memory, as a fetched results controller does before the changes are saved
            XCTAssertFalse(ImageProvider().albumPredicate(forAlbumWithID: 10).evaluate(with: image))
            XCTAssertTrue(ImageProvider().albumPredicate(forAlbumWithID: 11).evaluate(with: image))
            // Evaluated by SQLite
            try context.save()
            XCTAssertEqual(try imageIDs(ofAlbum: 10, in: context), [2])
            XCTAssertEqual(try imageIDs(ofAlbum: 11, in: context), [1, 2])
            XCTAssertEqual(image.albumsOfCurrentUser.map(\.pwgID), [11])
            XCTAssertEqual(image.albums?.count, 3)

            // The other account still sees the image
            ServerVars.shared.username = "other"
            XCTAssertEqual(try imageIDs(ofAlbum: 10, in: context), [1, 2])
        }
    }
}
