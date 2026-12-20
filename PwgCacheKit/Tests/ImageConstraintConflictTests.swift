//
//  ImageConstraintConflictTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 06/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import XCTest
@testable import PwgCacheKit

/**
 Pins how Core Data resolves conflicts between two contexts writing the same image,
 with the merge policy and context settings of `DataController.newTaskContext()`.

 The image `uuid` is meant to become a value derived from the server and the image ID,
 so that two contexts importing the same new image at the same time collide on the
 uniqueness constraint of `Image.uuid` instead of creating a duplicate. Before relying
 on it, these tests check what the merge policy does with such a collision:
 — whether the second save succeeds and leaves a single image,
 — whether the album links of both contexts are kept,
 — whether the `Sizes` of the losing image is left orphaned,
 — whether a property set by the first context only (e.g. by `pwg.images.getInfo`)
   survives an insert of the second context which left it at its default value:
   it does not, the second insert resets it.

 The last tests check the same for two contexts updating an image already stored,
 which is what happens today when the album view and another import touch the same image.

 Plain `NSManagedObject` instances and key-value coding are used so that the tests
 exercise Core Data alone, not the update logic of `Image`.
 */
final class ImageConstraintConflictTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var storeURL: URL!

    // MARK: - Setup

    override func setUpWithError() throws {
        try super.setUpWithError()

        // Uniqueness constraints are only enforced by SQLite stores
        let model = NSManagedObjectModel.managedObjectModel(forVersion: .current)
        storeURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("\(UUID().uuidString).sqlite")
        container = NSPersistentContainer(name: "DataModel", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: storeURL)
        description.type = NSSQLiteStoreType
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]

        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }

        // Albums A, B and C exist before any image is imported
        let context = newTaskContext()
        try context.performAndWait {
            for name in ["A", "B", "C"] {
                let album = Self.insert("Album", into: context)
                album.setValue("album-\(name)", forKey: "uuid")
            }
            try context.save()
        }
    }

    override func tearDownWithError() throws {
        if let coordinator = container?.persistentStoreCoordinator {
            for store in coordinator.persistentStores {
                try coordinator.remove(store)
            }
        }
        if let storeURL {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
            }
        }
        container = nil
        storeURL = nil
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    /// Same settings as DataController.newTaskContext(autoMergingChanges: false)
    private func newTaskContext() -> NSManagedObjectContext {
        let context = container.newBackgroundContext()
        context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        context.automaticallyMergesChangesFromParent = false
        context.shouldDeleteInaccessibleFaults = true
        return context
    }

    /// The helpers below are static so that the perform blocks calling them do not capture the test case,
    /// and the tests pass object IDs to those blocks rather than managed objects.

    /// Inserts an object whose required attributes without default value get a placeholder
    private static func insert(_ entityName: String, into context: NSManagedObjectContext) -> NSManagedObject {
        let entity = context.persistentStoreCoordinator!.managedObjectModel.entitiesByName[entityName]!
        let object = NSManagedObject(entity: entity, insertInto: context)
        for (name, attribute) in entity.attributesByName
        where attribute.isOptional == false && attribute.defaultValue == nil {
            switch attribute.attributeType {
            case .stringAttributeType:
                object.setValue("\(name)", forKey: name)
            case .dateAttributeType:
                object.setValue(Date(timeIntervalSinceReferenceDate: 0), forKey: name)
            case .transformableAttributeType where attribute.attributeValueClassName == "NSAttributedString":
                object.setValue(NSAttributedString(string: name), forKey: name)
            default:
                break
            }
        }
        return object
    }

    private static func album(_ name: String, in context: NSManagedObjectContext) throws -> NSManagedObject {
        let request = NSFetchRequest<NSManagedObject>(entityName: "Album")
        request.predicate = NSPredicate(format: "uuid == %@", "album-\(name)")
        return try XCTUnwrap(context.fetch(request).first)
    }

    private static func images(in context: NSManagedObjectContext) throws -> [NSManagedObject] {
        try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "Image"))
    }

    /// Inserts image 1 of the server with its Sizes, linked to the given album
    @discardableResult
    private static func insertImage(linkedTo albumName: String, title: String,
                                    in context: NSManagedObjectContext) throws -> NSManagedObject {
        let image = insert("Image", into: context)
        image.setValue(Self.imageUUID, forKey: "uuid")
        image.setValue(Int64(1), forKey: "pwgID")
        image.setValue(title, forKey: "titleStr")
        image.setValue(insert("Sizes", into: context), forKey: "sizes")
        image.mutableSetValue(forKey: "albums").add(try album(albumName, in: context))
        return image
    }

    /// The UUID derived from the server and the image ID
    private static let imageUUID = "server-uuid-1"

    /// Saves image 1 linked to album A, as a single import would
    private func storeImageLinkedToAlbumA() throws {
        let context = newTaskContext()
        try context.performAndWait {
            try Self.insertImage(linkedTo: "A", title: "first", in: context)
            try context.save()
        }
    }

    /// Reads the stored state with a fresh context
    private func storedState() throws -> (images: Int, sizes: Int, albums: Set<String>,
                                          title: String, fileSize: Int64, latitude: Double,
                                          hasSizes: Bool) {
        let context = newTaskContext()
        return try context.performAndWait {
            let images = try Self.images(in: context)
            let sizes = try context.count(for: NSFetchRequest<NSManagedObject>(entityName: "Sizes"))
            let image = try XCTUnwrap(images.first)
            let albums = (image.value(forKey: "albums") as? Set<NSManagedObject> ?? [])
                .compactMap { $0.value(forKey: "uuid") as? String }
            return (images.count, sizes, Set(albums),
                    image.value(forKey: "titleStr") as? String ?? "",
                    image.value(forKey: "fileSize") as? Int64 ?? 0,
                    image.value(forKey: "latitude") as? Double ?? 0,
                    image.value(forKey: "sizes") != nil)
        }
    }

    // MARK: - Two Contexts Inserting the Same Image

    /**
     Context 1 and context 2 both find no image 1 in the store and insert it.
     Context 1 links it to album A, sets its file size and location (as getInfo would),
     and saves first. Context 2 links it to album B and leaves those properties at their
     default value (as getImages would), then saves.
     */
    private func saveConcurrentInserts() throws {
        let context1 = newTaskContext()
        let context2 = newTaskContext()

        // Both contexts look for the image before either saves
        try context1.performAndWait { XCTAssertTrue(try Self.images(in: context1).isEmpty) }
        try context2.performAndWait { XCTAssertTrue(try Self.images(in: context2).isEmpty) }

        try context1.performAndWait {
            let image = try Self.insertImage(linkedTo: "A", title: "first", in: context1)
            image.setValue(Int64(1_024_000), forKey: "fileSize")
            image.setValue(45.0, forKey: "latitude")
            try context1.save()
        }
        try context2.performAndWait {
            try Self.insertImage(linkedTo: "B", title: "second", in: context2)
            try context2.save()
        }
    }

    func testConcurrentInsertsLeaveASingleImage() throws {
        XCTAssertNoThrow(try saveConcurrentInserts(), "The second save should resolve the constraint conflict")
        XCTAssertEqual(try storedState().images, 1)
    }

    func testConcurrentInsertsKeepTheAlbumLinksOfBothContexts() throws {
        try saveConcurrentInserts()
        XCTAssertEqual(try storedState().albums, ["album-A", "album-B"])
    }

    func testConcurrentInsertsLeaveNoOrphanedSizes() throws {
        try saveConcurrentInserts()
        let state = try storedState()
        XCTAssertTrue(state.hasSizes, "The remaining image should keep a Sizes object")
        XCTAssertEqual(state.sizes, 1, "The Sizes object of the losing image should not be left behind")
    }

    func testConcurrentInsertsGiveTheLastSavedValuesPriority() throws {
        try saveConcurrentInserts()
        XCTAssertEqual(try storedState().title, "second")
    }

    /**
     The inserted image of the context saving last wins as a whole, default values included:
     the file size and location set by the first context are reset. This only happens when
     both contexts insert the same image at the same time — once stored, the image is updated
     and the changes are merged property by property (see the tests below). The reset of
     `dateGetInfos` that comes with it marks the image as unknown again, so its details
     are fetched again later.
     */
    func testConcurrentInsertsResetPropertiesOnlySetByTheFirstContext() throws {
        try saveConcurrentInserts()
        let state = try storedState()
        XCTAssertEqual(state.fileSize, 0, "The file size set by the first context is reset")
        XCTAssertEqual(state.latitude, 0, "The location set by the first context is reset")
    }

    // MARK: - Two Contexts Updating a Stored Image

    /// Both contexts fetch the stored image before either of them saves
    /// Each context keeps its instance registered, which object(with:) returns in the tests.
    private func fetchImageInTwoContexts() throws -> (NSManagedObjectContext, NSManagedObjectID,
                                                      NSManagedObjectContext, NSManagedObjectID) {
        try storeImageLinkedToAlbumA()
        let context1 = newTaskContext()
        let context2 = newTaskContext()
        let image1 = try context1.performAndWait { try Self.fetchImageFiringFaults(in: context1) }
        let image2 = try context2.performAndWait { try Self.fetchImageFiringFaults(in: context2) }
        return (context1, image1, context2, image2)
    }

    /// Fetches the stored image and fires its faults so that the context holds the stored snapshot
    private static func fetchImageFiringFaults(in context: NSManagedObjectContext) throws -> NSManagedObjectID {
        let image = try XCTUnwrap(try images(in: context).first)
        _ = image.value(forKey: "albums") as? Set<NSManagedObject>
        return image.objectID
    }

    func testConcurrentUpdatesKeepTheAlbumLinksAddedByBothContexts() throws {
        let (context1, image1, context2, image2) = try fetchImageInTwoContexts()
        try context1.performAndWait {
            context1.object(with: image1).mutableSetValue(forKey: "albums").add(try Self.album("B", in: context1))
            try context1.save()
        }
        try context2.performAndWait {
            context2.object(with: image2).mutableSetValue(forKey: "albums").add(try Self.album("C", in: context2))
            XCTAssertNoThrow(try context2.save())
        }
        XCTAssertEqual(try storedState().albums, ["album-A", "album-B", "album-C"])
    }

    func testConcurrentUpdatesKeepARemovalAndAnAddition() throws {
        let (context1, image1, context2, image2) = try fetchImageInTwoContexts()
        // The album view unlinks the image from album A…
        try context1.performAndWait {
            context1.object(with: image1).mutableSetValue(forKey: "albums").remove(try Self.album("A", in: context1))
            try context1.save()
        }
        // …while another import links it to album B
        try context2.performAndWait {
            context2.object(with: image2).mutableSetValue(forKey: "albums").add(try Self.album("B", in: context2))
            XCTAssertNoThrow(try context2.save())
        }
        XCTAssertEqual(try storedState().albums, ["album-B"])
    }

    func testConcurrentUpdatesKeepPropertiesChangedByEachContext() throws {
        let (context1, image1, context2, image2) = try fetchImageInTwoContexts()
        try context1.performAndWait {
            context1.object(with: image1).setValue(Int64(1_024_000), forKey: "fileSize")
            try context1.save()
        }
        try context2.performAndWait {
            context2.object(with: image2).setValue("second", forKey: "titleStr")
            XCTAssertNoThrow(try context2.save())
        }
        let state = try storedState()
        XCTAssertEqual(state.fileSize, 1_024_000)
        XCTAssertEqual(state.title, "second")
    }
}
