//
//  ImageIdentityMigrationTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 06/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import XCTest
@testable import PwgCacheKit

/**
 Checks that ImageIdentityMigration gives every image the uuid derived from its server
 and Piwigo ID, merges the duplicates of an image without losing their album links or
 location, deletes the images without server, and changes nothing when run again.
 */
final class ImageIdentityMigrationTests: XCTestCase {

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

        // Servers S1 and S2, albums A and B
        let context = newTaskContext()
        try context.performAndWait {
            for name in ["S1", "S2"] {
                Self.insert("Server", into: context).setValue(name, forKey: "uuid")
            }
            for name in ["A", "B"] {
                Self.insert("Album", into: context).setValue("album-\(name)", forKey: "uuid")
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
        Self.newTaskContext(of: container)
    }

    private static func newTaskContext(of container: NSPersistentContainer) -> NSManagedObjectContext {
        let context = container.newBackgroundContext()
        context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        context.automaticallyMergesChangesFromParent = false
        context.shouldDeleteInaccessibleFaults = true
        return context
    }

    private func migration(batchSize: Int) -> ImageIdentityMigration {
        let container = self.container!
        return ImageIdentityMigration(batchSize: batchSize) { Self.newTaskContext(of: container) }
    }

    /// Inserts an object whose required attributes without default value get a placeholder
    @discardableResult
    private static func insert(_ entityName: String, into context: NSManagedObjectContext) -> NSManagedObject {
        /// Static, with the model of the context, so that the perform blocks calling it do not capture the test case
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

    private static func object(_ entityName: String, withUUID uuid: String,
                        in context: NSManagedObjectContext) throws -> NSManagedObject {
        let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
        request.predicate = NSPredicate(format: "uuid == %@", uuid)
        return try XCTUnwrap(context.fetch(request).first)
    }

    /// Stores an image with its Sizes, by default with a random uuid as before v4.5
    @discardableResult
    private func storeImage(_ pwgID: Int64, ofServer serverUUID: String?,
                            uuid: String = UUID().uuidString, albums: [String] = [],
                            fileSize: Int64 = 0, dateGetInfos: TimeInterval = 0,
                            latitude: Double = 0, longitude: Double = 0) throws -> String {
        let context = newTaskContext()
        try context.performAndWait {
            let image = Self.insert("Image", into: context)
            image.setValue(uuid, forKey: "uuid")
            image.setValue(pwgID, forKey: "pwgID")
            image.setValue(fileSize, forKey: "fileSize")
            // Scalar date: only accepted through the typed accessor
            try XCTUnwrap(image as? Image).dateGetInfos = dateGetInfos
            image.setValue(latitude, forKey: "latitude")
            image.setValue(longitude, forKey: "longitude")
            image.setValue(Self.insert("Sizes", into: context), forKey: "sizes")
            if let serverUUID {
                image.setValue(try Self.object("Server", withUUID: serverUUID, in: context), forKey: "server")
            }
            for name in albums {
                image.mutableSetValue(forKey: "albums").add(try Self.object("Album", withUUID: "album-\(name)", in: context))
            }
            try context.save()
        }
        return uuid
    }

    private struct StoredImage: Equatable {
        let uuid: String
        let pwgID: Int64
        let server: String?
        let albums: Set<String>
        let fileSize: Int64
        let latitude: Double
        let longitude: Double
    }

    /// The images of the store sorted by server and ID
    private func storedImages() throws -> [StoredImage] {
        let context = newTaskContext()
        return try context.performAndWait {
            try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "Image")).map { image in
                StoredImage(
                    uuid: image.value(forKey: "uuid") as? String ?? "",
                    pwgID: image.value(forKey: "pwgID") as? Int64 ?? 0,
                    server: (image.value(forKey: "server") as? NSManagedObject)?.value(forKey: "uuid") as? String,
                    albums: Set((image.value(forKey: "albums") as? Set<NSManagedObject> ?? [])
                        .compactMap { $0.value(forKey: "uuid") as? String }),
                    fileSize: image.value(forKey: "fileSize") as? Int64 ?? 0,
                    latitude: image.value(forKey: "latitude") as? Double ?? 0,
                    longitude: image.value(forKey: "longitude") as? Double ?? 0)
            }
            .sorted { ($0.server ?? "", $0.pwgID) < ($1.server ?? "", $1.pwgID) }
        }
    }

    private func count(of entityName: String) throws -> Int {
        let context = newTaskContext()
        return try context.performAndWait {
            try context.count(for: NSFetchRequest<NSManagedObject>(entityName: entityName))
        }
    }

    // MARK: - Tests

    func testUUIDDerivation() {
        XCTAssertEqual(Image.uuid(forImageWithID: 42, ofServerWithUUID: "S1"), "S1-42")
    }

    func testDerivesTheUUIDOfEveryImageOfEveryServer() throws {
        // Same image IDs on both servers, more images than the batch size
        for pwgID in Int64(1)...7 {
            try storeImage(pwgID, ofServer: "S1")
            try storeImage(pwgID, ofServer: "S2")
        }

        let report = try migration(batchSize: 3).run()

        XCTAssertEqual(report, ImageIdentityMigration.Report(images: 14, duplicates: 0, orphans: 0))
        let images = try storedImages()
        XCTAssertEqual(images.count, 14)
        for image in images {
            XCTAssertEqual(image.uuid, "\(image.server ?? "?")-\(image.pwgID)")
        }
    }

    func testMergesTheDuplicatesIntoTheMostCompleteInstance() throws {
        // Image 2 of S1 was imported twice: once with its location only, once with its details
        try storeImage(1, ofServer: "S1")
        try storeImage(2, ofServer: "S1", albums: ["A"], latitude: 45, longitude: 5)
        try storeImage(2, ofServer: "S1", albums: ["B"], fileSize: 1_024_000, dateGetInfos: 100)
        try storeImage(3, ofServer: "S1")
        // Image 2 of S2 is another image
        try storeImage(2, ofServer: "S2", albums: ["A"])

        // A batch size of 1 checks that all instances of an image are processed together
        let report = try migration(batchSize: 1).run()

        XCTAssertEqual(report, ImageIdentityMigration.Report(images: 4, duplicates: 1, orphans: 0))
        let images = try storedImages()
        XCTAssertEqual(images.map(\.uuid), ["S1-1", "S1-2", "S1-3", "S2-2"])
        let merged = images[1]
        XCTAssertEqual(merged.fileSize, 1_024_000, "The instance with details should be kept")
        XCTAssertEqual(merged.albums, ["album-A", "album-B"], "The album links of both instances should be kept")
        XCTAssertEqual(merged.latitude, 45, "The location of the duplicate should be kept")
        XCTAssertEqual(merged.longitude, 5)
        XCTAssertEqual(images[3].albums, ["album-A"])
        XCTAssertEqual(try count(of: "Sizes"), 4, "The Sizes of the deleted duplicate should be deleted")
    }

    func testMergesADuplicateHoldingTheDerivedUUIDAlready() throws {
        // The share extension created an instance with the derived uuid next to an older, complete one
        try storeImage(2, ofServer: "S1", uuid: "S1-2", albums: ["B"])
        try storeImage(2, ofServer: "S1", albums: ["A"], fileSize: 1_024_000, dateGetInfos: 100)

        let report = try migration(batchSize: 10).run()

        XCTAssertEqual(report.duplicates, 1)
        let images = try storedImages()
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(images.first?.uuid, "S1-2")
        XCTAssertEqual(images.first?.fileSize, 1_024_000)
        XCTAssertEqual(images.first?.albums, ["album-A", "album-B"])
    }

    func testDeletesTheImagesWithoutServer() throws {
        try storeImage(1, ofServer: "S1")
        try storeImage(2, ofServer: nil)
        try storeImage(3, ofServer: nil)

        let report = try migration(batchSize: 1).run()

        XCTAssertEqual(report, ImageIdentityMigration.Report(images: 1, duplicates: 0, orphans: 2))
        XCTAssertEqual(try storedImages().map(\.uuid), ["S1-1"])
        XCTAssertEqual(try count(of: "Sizes"), 1)
    }

    func testRunningTwiceChangesNothing() throws {
        try storeImage(1, ofServer: "S1", albums: ["A"])
        try storeImage(1, ofServer: "S1", albums: ["B"])
        try storeImage(2, ofServer: "S2")
        try migration(batchSize: 10).run()
        let migrated = try storedImages()

        let report = try migration(batchSize: 10).run()

        XCTAssertEqual(report, ImageIdentityMigration.Report(images: 2, duplicates: 0, orphans: 0))
        XCTAssertEqual(try storedImages(), migrated)
    }

    func testReportsProgressUpToCompletion() throws {
        for pwgID in Int64(1)...5 {
            try storeImage(pwgID, ofServer: "S1")
        }
        try storeImage(6, ofServer: nil)

        var steps = [Float]()
        try migration(batchSize: 2).run { steps.append($0) }

        XCTAssertEqual(steps.last, 1)
        XCTAssertEqual(steps, steps.sorted(), "The progress should never go backwards")
    }

    func testInterruptedMigrationCanBeRestarted() throws {
        for pwgID in Int64(1)...5 {
            try storeImage(pwgID, ofServer: "S1")
        }

        // The app is about to be suspended after the second batch
        var steps = 0
        XCTAssertThrowsError(try migration(batchSize: 1).run { _ in
            steps += 1
            if steps == 3 { throw DataMigrationError.timeout }      // First call: orphans
        }) { error in
            XCTAssertEqual(error as? DataMigrationError, .timeout)
        }
        XCTAssertEqual(try storedImages().filter({ $0.uuid.hasPrefix("S1-") }).count, 2,
                       "The batches processed before the interruption should be saved")

        try migration(batchSize: 1).run()
        XCTAssertEqual(try storedImages().map(\.uuid), ["S1-1", "S1-2", "S1-3", "S1-4", "S1-5"])
    }

    func testEmptyStore() throws {
        XCTAssertEqual(try migration(batchSize: 10).run(), ImageIdentityMigration.Report())
    }
}
