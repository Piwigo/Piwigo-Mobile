//
//  ImagesMissingDetailsTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 17/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import PwgKit
import XCTest
@testable import PwgCacheKit

/**
 Checks when the background task fetching the image details considers that images remain:
 it is no longer scheduled as soon as `hasImagesMissingDetails(ignoring:inContext:)` returns false.
 */
final class ImagesMissingDetailsTests: XCTestCase {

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

    /// Stores images of an account, given the file size of each image ID
    private func storeImages(_ fileSizes: [Int64: Int64], ofUser username: String, onServer path: String) throws {
        let context = container.newBackgroundContext()
        try context.performAndWait {
            let server = Self.insert("Server", into: context)
            server.setValue(path, forKey: "path")
            let user = Self.insert("User", into: context)
            user.setValue(username, forKey: "username")
            user.setValue(server, forKey: "server")
            for (imageID, fileSize) in fileSizes {
                let image = Self.insert("Image", into: context)
                image.setValue(imageID, forKey: "pwgID")
                image.setValue(fileSize, forKey: "fileSize")
                image.setValue(Self.insert("Sizes", into: context), forKey: "sizes")
                image.setValue(server, forKey: "server")
                image.mutableSetValue(forKey: "users").add(user)
            }
            try context.save()
        }
    }

    private func hasImagesMissingDetails(ignoring imageIDs: Set<Int64> = []) -> Bool {
        ImageProvider().hasImagesMissingDetails(ignoring: imageIDs, inContext: container.newBackgroundContext())
    }

    func testNoImage() {
        XCTAssertFalse(hasImagesMissingDetails())
    }

    func testAllImagesHaveDetails() throws {
        try storeImages([1: 1024, 2: 2048], ofUser: "user", onServer: "https://example.test")
        XCTAssertFalse(hasImagesMissingDetails())
    }

    func testImageWithoutDetails() throws {
        try storeImages([1: 1024, 2: 0], ofUser: "user", onServer: "https://example.test")
        XCTAssertTrue(hasImagesMissingDetails())
        XCTAssertTrue(hasImagesMissingDetails(ignoring: [1]))
    }

    func testImagesRefusedByServerAreIgnored() throws {
        try storeImages([1: 0, 2: 0], ofUser: "user", onServer: "https://example.test")
        XCTAssertTrue(hasImagesMissingDetails(ignoring: [1]))
        XCTAssertFalse(hasImagesMissingDetails(ignoring: [1, 2]))
    }

    func testImagesOfOtherAccountsAreIgnored() throws {
        try storeImages([1: 1024], ofUser: "user", onServer: "https://example.test")
        try storeImages([2: 0], ofUser: "user", onServer: "https://other.test")
        XCTAssertFalse(hasImagesMissingDetails())
    }

    /// The details of the two groups are requested with different lists of properties (see pwgImagesGetListContent)
    func testSeparatesUnknownFromOutdatedDetails() throws {
        try storeImages([1: 0, 2: 2048, 3: 0, 4: 1024], ofUser: "user", onServer: "https://example.test")
        // Image 4 was fetched just now, the date of the others is the oldest one
        let context = container.newBackgroundContext()
        try context.performAndWait {
            let images = try context.fetch(ImageProvider().fetchRequestOfImage(inContext: context, withIds: [4]))
            try XCTUnwrap(images.first).dateGetInfos = Date.timeIntervalSinceReferenceDate
            try context.save()
        }

        func IDs(limit: Int) -> (unknown: [Int64], outdated: [Int64]) {
            ImageProvider().getIDsOfImagesMissingDetails(refreshingDetailsOlderThan: 3600, limit: limit,
                                                         inContext: container.newBackgroundContext())
        }
        XCTAssertEqual(IDs(limit: 10).unknown, [1, 3])
        XCTAssertEqual(IDs(limit: 10).outdated, [2])
        XCTAssertEqual(IDs(limit: 2).unknown, [1, 3])
        XCTAssertEqual(IDs(limit: 2).outdated, [])
    }

    /// Runs of the background task request up to 10,000 images since Piwigo 17
    func testIgnoresManyImages() throws {
        try storeImages([1: 0, 20_000: 0], ofUser: "user", onServer: "https://example.test")
        XCTAssertTrue(hasImagesMissingDetails(ignoring: Set(1...10_000)))
        XCTAssertFalse(hasImagesMissingDetails(ignoring: Set(1...9_999).union([20_000])))
    }
}
