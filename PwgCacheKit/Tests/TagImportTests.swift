//
//  TagImportTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 29/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import PwgKit
import XCTest
@testable import PwgCacheKit

/**
 Checks that a tag carried by several images of the same batch is added once to the cache,
 and that the copies created by former versions of the app are merged.
 */
final class TagImportTests: XCTestCase {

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

    private static func insertServer(_ path: String, into context: NSManagedObjectContext) -> NSManagedObject {
        let server = insert("Server", into: context)
        server.setValue(path, forKey: "path")
        return server
    }

    private static func insertTag(_ tagID: Int32, count: Int64, server: NSManagedObject,
                                  into context: NSManagedObjectContext) throws -> Tag {
        let tag = try XCTUnwrap(insert("Tag", into: context) as? Tag)
        tag.pwgID = tagID
        tag.name = "Tag \(tagID)"
        tag.numberOfImagesUnderTag = count
        tag.setValue(server, forKey: "server")
        return tag
    }

    private static func tags(ofServer path: String, in context: NSManagedObjectContext) throws -> [Tag] {
        let request = Tag.fetchRequest()
        request.predicate = NSPredicate(format: "server.path == %@", path)
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(Tag.pwgID), ascending: true)]
        return try context.fetch(request)
    }

    /// A new tag is given once per image which carries it
    func testTagOfSeveralImagesIsAddedOnce() throws {
        let context = container.newBackgroundContext()
        try context.performAndWait {
            _ = Self.insertServer("https://example.test", into: context)
            try context.save()

            let batch = [TagGetInfo(id: .integer(103), name: "Cities"), TagGetInfo(id: .integer(83), name: "Animals"),
                         TagGetInfo(id: .integer(103), name: "Cities"), TagGetInfo(id: .integer(103), name: "Cities")]
            _ = try TagProvider().importOneBatch(batch, tagIDs: Set<Int32>(), inContext: context)
            try context.save()

            let tags = try Self.tags(ofServer: "https://example.test", in: context)
            XCTAssertEqual(tags.map(\.pwgID), [83, 103])
            XCTAssertEqual(tags.map(\.name), ["Animals", "Cities"])
        }
    }

    /// The tags deleted on the server are deleted with the last batch, even if this one is full (256 tags)
    func testTagsDeletedOnServerAreDeletedWithTheLastBatch() throws {
        let context = container.newBackgroundContext()
        try context.performAndWait {
            let server = Self.insertServer("https://example.test", into: context)
            _ = try Self.insertTag(1000, count: 3, server: server, into: context)
            try context.save()

            let batch = (1...256).map { TagGetInfo(id: .integer($0), name: "Tag \($0)") }
            let tagIDs = try TagProvider().importOneBatch(batch, tagIDs: nil, inContext: context)
            try context.save()
            XCTAssertEqual(tagIDs, [1000])
            XCTAssertEqual(try Self.tags(ofServer: "https://example.test", in: context).count, 257)

            _ = try TagProvider().importOneBatch(batch, tagIDs: tagIDs, isLastBatch: true, inContext: context)
            try context.save()
            let tags = try Self.tags(ofServer: "https://example.test", in: context)
            XCTAssertEqual(tags.map(\.pwgID), Array(1...256))
        }
    }

    /// The copy kept is the one whose number of images is known, and it gets the images and uploads of the others
    func testCopiesInCacheAreMerged() throws {
        let context = container.newBackgroundContext()
        try context.performAndWait {
            let server = Self.insertServer("https://example.test", into: context)
            let otherServer = Self.insertServer("https://other.test", into: context)
            let copies = try [Int64.max, 7, Int64.max].map {
                try Self.insertTag(103, count: $0, server: server, into: context)
            }
            let otherTag = try Self.insertTag(83, count: 2, server: server, into: context)
            _ = try Self.insertTag(103, count: 5, server: otherServer, into: context)
            let images = (1...4).map { imageID in
                let image = Self.insert("Image", into: context)
                image.setValue(Int64(imageID), forKey: "pwgID")
                image.setValue(Self.insert("Sizes", into: context), forKey: "sizes")
                image.setValue(server, forKey: "server")
                return image
            }
            // One image with all copies, one image per copy
            images[0].setValue(Set(copies + [otherTag]), forKey: "tags")
            for (image, tag) in zip(images.dropFirst(), copies) { image.setValue(Set([tag]), forKey: "tags") }
            let upload = Self.insert("Upload", into: context)
            upload.setValue(Int64.zero, forKey: "imageId")
            upload.setValue(Set([copies[2]]), forKey: "tags")
            try context.save()

            _ = try TagProvider().importOneBatch([], tagIDs: Set<Int32>(), inContext: context)

            // The images are updated with the tags of the server before the context is saved
            XCTAssertEqual((server.value(forKey: "tags") as? Set<Tag>)?.count, 2)
            try context.save()
            context.reset()

            let tags = try Self.tags(ofServer: "https://example.test", in: context)
            XCTAssertEqual(tags.map(\.pwgID), [83, 103])
            XCTAssertEqual(tags.last?.numberOfImagesUnderTag, 7)
            XCTAssertEqual(tags.last?.images.map({ $0.map(\.pwgID).sorted() }), [1, 2, 3, 4])
            XCTAssertEqual(tags.last?.uploads?.count, 1)
            XCTAssertEqual(tags.first?.images?.count, 1)
            XCTAssertEqual(try Self.tags(ofServer: "https://other.test", in: context).count, 1)
        }
    }
}
