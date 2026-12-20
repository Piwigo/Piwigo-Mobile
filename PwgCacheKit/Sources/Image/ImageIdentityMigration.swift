//
//  ImageIdentityMigration.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 06/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import os
import Foundation
import CoreData
import PwgKit

/**
 Gives every image of the store the uuid derived from its server and its Piwigo ID.

 Images used to get a random uuid, so the uniqueness constraint of `Image.uuid` could not
 prevent two contexts importing the same new image at the same time from creating two
 instances of it. With a derived uuid, the two instances collide on the constraint and the
 merge policy keeps a single one (see ImageConstraintConflictTests).

 The migration:
 — deletes the images which belong to no server (they cannot be presented),
 — merges the duplicates of an image: the most complete instance is kept, it receives the
   albums, users and tags of the others, and their location if it has none,
 — sets the derived uuid of the remaining images.

 The images are processed server after server. Their IDs are listed once, then the duplicates
 are merged and finally the uuids are set, in batches. Each batch is saved and the context
 reset so that the memory footprint remains low. Running the migration again on a migrated
 store changes nothing, so an interrupted migration can be restarted from the beginning.

 Batches must be fetched by object ID. Core Data stores hold no SQLite statistics, so a range
 of image IDs combined with the server is searched with the index of the server only: every
 batch would read all the images of the server (more than 60 MB for 50,000 images).
 */
public struct ImageIdentityMigration: Sendable {

    // Logs the migration
    /// sudo log collect --device --start '2023-04-07 15:00:00' --output piwigo.logarchive
    static let logger = PwgLogger(subsystem: "org.piwigo.cacheKit", category: "ImageIdentityMigration")

    /// What the migration did
    public struct Report: Equatable, Sendable {
        public var images = 0           // Number of images kept
        public var duplicates = 0       // Number of duplicates deleted
        public var orphans = 0          // Number of images without server deleted
    }

    private let batchSize: Int
    private let makeContext: @Sendable () -> NSManagedObjectContext

    /// - Parameters:
    ///   - batchSize: Minimum number of images processed before each save
    ///   - makeContext: Returns the private queue context performing the migration
    public init(batchSize: Int = 1000, makeContext: @escaping @Sendable () -> NSManagedObjectContext) {
        self.batchSize = max(1, batchSize)
        self.makeContext = makeContext
    }

    /// Performs the migration and reports the progress between 0 and 1
    /// The batches are saved before reporting the progress, so `progress` may throw to interrupt the migration.
    /// Each step is performed on the queue of the context, and the progress is reported from the calling thread
    /// between two steps, so that `progress` needs not be Sendable.
    @discardableResult
    public func run(progress: (Float) throws -> Void = { _ in }) throws -> Report {
        let context = makeContext()
        var report = Report()
        let total = try context.performAndWait {
            try context.count(for: Image.fetchRequest())
        }
        guard total > 0 else { return report }
        var processed = 0

        // Delete the images which belong to no server
        report.orphans = try context.performAndWait {
            try deleteOrphans(in: context)
        }
        processed += report.orphans
        try progress(Float(processed) / Float(total))

        // Process the images server after server
        let serverIDs = try context.performAndWait {
            let serverRequest = NSFetchRequest<NSManagedObjectID>(entityName: "Server")
            serverRequest.resultType = .managedObjectIDResultType
            return try context.fetch(serverRequest)
        }
        for serverID in serverIDs {
            // List the images, then separate those which are stored once from the others
            let listing = try context.performAndWait { () throws -> (String, [NSManagedObjectID], [[NSManagedObjectID]])? in
                guard let serverUUID = (try context.existingObject(with: serverID) as? Server)?.uuid,
                      serverUUID.isEmpty == false
                else { return nil }
                let (uniqueIDs, duplicateIDs) = try images(ofServer: serverID, in: context)
                return (serverUUID, uniqueIDs, duplicateIDs)
            }
            guard let (serverUUID, uniqueIDs, duplicateIDs) = listing
            else { continue }

            // Merge the duplicates, then save before assigning the uuids
            /// A deleted duplicate might hold the derived uuid already (e.g. created by the share extension).
            var survivorIDs = [NSManagedObjectID]()
            for batch in batches(of: duplicateIDs) {
                let (survivors, deleted) = try context.performAndWait {
                    try mergeDuplicates(batch, in: context)
                }
                survivorIDs += survivors
                report.duplicates += deleted
                processed += deleted
                try progress(min(1, Float(processed) / Float(total)))
            }

            // Assign the derived uuids
            let imageIDs = uniqueIDs + survivorIDs
            for start in stride(from: 0, to: imageIDs.count, by: batchSize) {
                let batch = Array(imageIDs[start..<min(start + batchSize, imageIDs.count)])
                report.images += try context.performAndWait {
                    try deriveUUIDs(ofImages: batch, ofServerWithUUID: serverUUID, in: context)
                }
                processed += batch.count
                try progress(min(1, Float(processed) / Float(total)))
            }
        }

        ImageIdentityMigration.logger.notice("\(report.images) images migrated, \(report.duplicates) duplicates and \(report.orphans) orphans deleted.")
        return report
    }

    
    // MARK: - Steps
    /// Deletes the images which belong to no server
    private func deleteOrphans(in context: NSManagedObjectContext) throws -> Int {
        let request = Image.fetchRequest()
        request.predicate = NSPredicate(format: "server == nil")
        request.fetchLimit = batchSize
        var count = 0
        while true {
            let orphans = try context.fetch(request)
            if orphans.isEmpty { break }
            orphans.forEach { context.delete($0) }
            try context.save()
            context.reset()
            count += orphans.count
        }
        return count
    }

    /// The images of a server which are stored once, and the instances of each image stored several times.
    /// Both are returned in the order of the rows, so that the batches read and write neighbouring pages.
    private func images(ofServer serverID: NSManagedObjectID, in context: NSManagedObjectContext)
    throws -> (unique: [NSManagedObjectID], duplicates: [[NSManagedObjectID]]) {
        let objectID = NSExpressionDescription()
        objectID.name = "objectID"
        objectID.expression = NSExpression.expressionForEvaluatedObject()
        objectID.expressionResultType = .objectIDAttributeType

        /// Only the object ID and the image ID are fetched: the byServerLocationIndex index holds both,
        /// so no image is read. Sorting with a descriptor would make SQLite read all the images.
        let request = NSFetchRequest<NSDictionary>(entityName: "Image")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = [objectID, #keyPath(Image.pwgID)]
        request.predicate = NSPredicate(format: "server == %@", serverID)

        return try autoreleasepool {
            let rows = try context.fetch(request).compactMap { row -> (number: Int64, objectID: NSManagedObjectID, pwgID: Int64)? in
                guard let objectID = row["objectID"] as? NSManagedObjectID,
                      let pwgID = (row[#keyPath(Image.pwgID)] as? NSNumber)?.int64Value
                else { return nil }
                return (rowNumber(of: objectID), objectID, pwgID)
            }
            .sorted { $0.number < $1.number }
            var instanceCounts = [Int64 : Int](minimumCapacity: rows.count)
            rows.forEach { instanceCounts[$0.pwgID, default: 0] += 1 }

            var unique = [NSManagedObjectID](), duplicates = [Int64 : [NSManagedObjectID]]()
            for row in rows {
                if instanceCounts[row.pwgID] == 1 {
                    unique.append(row.objectID)
                } else {
                    duplicates[row.pwgID, default: []].append(row.objectID)
                }
            }
            return (unique, duplicates.sorted(by: { $0.key < $1.key }).map(\.value))
        }
    }

    /// The row of an object in its table, 0 if unknown: the URI of an object ID ends with e.g. "p123"
    private func rowNumber(of objectID: NSManagedObjectID) -> Int64 {
        Int64(objectID.uriRepresentation().lastPathComponent.dropFirst()) ?? 0
    }

    /// Groups the duplicates in batches, keeping all the instances of an image in the same batch
    private func batches(of duplicates: [[NSManagedObjectID]]) -> [[[NSManagedObjectID]]] {
        var batches = [[[NSManagedObjectID]]](), batch = [[NSManagedObjectID]](), count = 0
        for instances in duplicates {
            batch.append(instances)
            count += instances.count
            if count >= batchSize {
                batches.append(batch)
                batch = []
                count = 0
            }
        }
        if batch.isEmpty == false { batches.append(batch) }
        return batches
    }

    /// Keeps one instance of each image, and returns the instances kept and the number of deleted ones
    private func mergeDuplicates(_ batch: [[NSManagedObjectID]], in context: NSManagedObjectContext)
    throws -> (survivors: [NSManagedObjectID], deleted: Int) {
        try autoreleasepool {
            let request = Image.fetchRequest()
            request.predicate = NSPredicate(format: "self IN %@", batch.flatMap({ $0 }))
            let images = Dictionary(uniqueKeysWithValues: try context.fetch(request).map { ($0.objectID, $0) })

            var survivors = [NSManagedObjectID](), deleted = 0
            for instances in batch.map({ $0.compactMap { images[$0] } }) where instances.isEmpty == false {
                let survivor = mostComplete(of: instances)
                for duplicate in instances where duplicate !== survivor {
                    merge(duplicate, into: survivor)
                    // Keep the cached files shared with the survivor
                    duplicate.server = nil
                    context.delete(duplicate)
                    deleted += 1
                }
                survivors.append(survivor.objectID)
            }
            try context.save()
            context.reset()
            return (survivors, deleted)
        }
    }

    /// Sets the uuid derived from the server and the image ID, and returns the number of images
    private func deriveUUIDs(ofImages objectIDs: [NSManagedObjectID], ofServerWithUUID serverUUID: String,
                             in context: NSManagedObjectContext) throws -> Int {
        try autoreleasepool {
            let request = Image.fetchRequest()
            request.predicate = NSPredicate(format: "self IN %@", objectIDs)
            request.returnsObjectsAsFaults = false
            let images = try context.fetch(request)
            for image in images {
                let newUUID = Image.uuid(forImageWithID: image.pwgID, ofServerWithUUID: serverUUID)
                if image.uuid != newUUID {
                    image.uuid = newUUID
                }
            }
            try context.save()
            context.reset()
            return images.count
        }
    }

    /// The instance whose details are known, the most recent ones first, then the one in most albums
    private func mostComplete(of instances: [Image]) -> Image {
        return instances.max { lhs, rhs in
            if (lhs.fileSize != 0) != (rhs.fileSize != 0) { return rhs.fileSize != 0 }
            if lhs.dateGetInfos != rhs.dateGetInfos { return lhs.dateGetInfos < rhs.dateGetInfos }
            return (lhs.albums?.count ?? 0) < (rhs.albums?.count ?? 0)
        }!
    }

    /// Gives the survivor the albums, users and tags of the duplicate, and its location if it has none
    private func merge(_ duplicate: Image, into survivor: Image) {
        if let albums = duplicate.albums, albums.isSubset(of: survivor.albums ?? []) == false {
            survivor.addToAlbums(albums)
        }
        if let users = duplicate.users, users.isSubset(of: survivor.users ?? []) == false {
            survivor.addToUsers(users)
        }
        if let tags = duplicate.tags, tags.isSubset(of: survivor.tags ?? []) == false {
            survivor.addToTags(tags)
        }
        if survivor.latitude == 0, survivor.longitude == 0,
           duplicate.latitude != 0 || duplicate.longitude != 0 {
            survivor.latitude = duplicate.latitude
            survivor.longitude = duplicate.longitude
        }
    }
}
