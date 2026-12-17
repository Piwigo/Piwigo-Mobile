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

 The images are processed server after server, in batches of consecutive image IDs so that
 all the instances of an image belong to the same batch. Each batch is saved and the context
 reset so that the memory footprint remains low. Running the migration again on a migrated
 store changes nothing, so an interrupted migration can be restarted from the beginning.
 */
public struct ImageIdentityMigration {

    // Logs the migration
    /// sudo log collect --device --start '2023-04-07 15:00:00' --output piwigo.logarchive
    static let logger = PwgLogger(subsystem: "org.piwigo.cacheKit", category: "ImageIdentityMigration")

    /// What the migration did
    public struct Report: Equatable {
        public var images = 0           // Number of images kept
        public var duplicates = 0       // Number of duplicates deleted
        public var orphans = 0          // Number of images without server deleted
    }

    private let batchSize: Int
    private let makeContext: () -> NSManagedObjectContext

    /// - Parameters:
    ///   - batchSize: Minimum number of images processed before each save
    ///   - makeContext: Returns the private queue context performing the migration
    public init(batchSize: Int = 1000, makeContext: @escaping () -> NSManagedObjectContext) {
        self.batchSize = max(1, batchSize)
        self.makeContext = makeContext
    }

    /// Performs the migration and reports the progress between 0 and 1
    /// The batches are saved before reporting the progress, so `progress` may throw to interrupt the migration.
    @discardableResult
    public func run(progress: (Float) throws -> Void = { _ in }) throws -> Report {
        let context = makeContext()
        return try context.performAndWait {
            var report = Report()
            let total = try context.count(for: Image.fetchRequest())
            guard total > 0 else { return report }
            var processed = 0

            // Delete the images which belong to no server
            report.orphans = try deleteOrphans(in: context)
            processed += report.orphans
            try progress(Float(processed) / Float(total))

            // Process the images server after server
            let serverRequest = NSFetchRequest<NSManagedObjectID>(entityName: "Server")
            serverRequest.resultType = .managedObjectIDResultType
            let serverIDs = try context.fetch(serverRequest)
            for serverID in serverIDs {
                guard let serverUUID = (try context.existingObject(with: serverID) as? Server)?.uuid,
                      serverUUID.isEmpty == false
                else { continue }

                var lastImageID = Int64.min
                while let upperImageID = try upperImageID(ofServer: serverID, after: lastImageID, in: context) {
                    // Images whose ID belongs to ]lastImageID, upperImageID]
                    let request = Image.fetchRequest()
                    request.predicate = NSPredicate(format: "server == %@ AND pwgID > %@ AND pwgID <= %@",
                                                    serverID, NSNumber(value: lastImageID), NSNumber(value: upperImageID))
                    request.sortDescriptors = [NSSortDescriptor(key: #keyPath(Image.pwgID), ascending: true)]
                    let images = try context.fetch(request)

                    // Merge the duplicates, then save before assigning the uuids
                    /// A deleted duplicate might hold the derived uuid already (e.g. created by the share extension).
                    var survivors = [Image]()
                    for (_, instances) in Dictionary(grouping: images, by: { $0.pwgID }) {
                        let survivor = mostComplete(of: instances)
                        for duplicate in instances where duplicate !== survivor {
                            merge(duplicate, into: survivor)
                            // Keep the cached files shared with the survivor
                            duplicate.server = nil
                            context.delete(duplicate)
                            report.duplicates += 1
                        }
                        survivors.append(survivor)
                    }
                    try context.save()

                    // Assign the derived uuids
                    for image in survivors {
                        let newUUID = Image.uuid(forImageWithID: image.pwgID, ofServerWithUUID: serverUUID)
                        if image.uuid != newUUID {
                            image.uuid = newUUID
                        }
                    }
                    try context.save()
                    context.reset()

                    report.images += survivors.count
                    processed += images.count
                    try progress(min(1, Float(processed) / Float(total)))
                    lastImageID = upperImageID
                }
            }

            ImageIdentityMigration.logger.notice("\(report.images) images migrated, \(report.duplicates) duplicates and \(report.orphans) orphans deleted.")
            return report
        }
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

    /// The ID of the last image of the next batch, nil when all images of the server were processed
    private func upperImageID(ofServer serverID: NSManagedObjectID, after imageID: Int64,
                              in context: NSManagedObjectContext) throws -> Int64? {
        let request = NSFetchRequest<NSDictionary>(entityName: "Image")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = [#keyPath(Image.pwgID)]
        request.predicate = NSPredicate(format: "server == %@ AND pwgID > %@", serverID, NSNumber(value: imageID))
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(Image.pwgID), ascending: true)]
        request.fetchLimit = batchSize
        return (try context.fetch(request).last?[#keyPath(Image.pwgID)] as? NSNumber)?.int64Value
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
