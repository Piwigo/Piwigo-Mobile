//
//  TagProvider.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 19/01/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//

import CoreData
import CoreMedia
import PwgKit

public final class TagProvider: Sendable {
        
    public init() {}    // To make this class public
    
    
    // MARK: - Import Tags
    /**
     Imports Tag properties into the Core Data store on a private queue,
     processing the record in batches to avoid a high memory footprint.
    */
    private let batchSize = 256
    public func importTags(from tagPropertiesArray: [TagGetInfo]) throws(PwgKitError) {
        // We keep IDs of tags to delete
        // Initialised and then updated at each iteration
        var tagToDeleteIDs: Set<Int32>? = nil

        // We shall perform at least one import in case where
        // the user did delete all tags or untag all photos
        guard tagPropertiesArray.isEmpty == false else {
            _ = try importOneBatch([TagGetInfo](), tagIDs: tagToDeleteIDs, isLastBatch: true)
            return
        }
        
        // Process records in batches to avoid a high memory footprint.
        let count = tagPropertiesArray.count
        
        // Determine the total number of batches.
        var numBatches = count / batchSize
        numBatches += count % batchSize > 0 ? 1 : 0
        
        // Loop over the batches
        for batchNumber in 0 ..< numBatches {
            
            // Determine the range for this batch.
            let batchStart = batchNumber * batchSize
            let batchEnd = batchStart + min(batchSize, count - batchNumber * batchSize)
            let range = batchStart..<batchEnd
            
            // Create a batch for this range from the decoded JSON.
            let tagsBatch = Array(tagPropertiesArray[range])
            
            // Stop the entire import if any batch is unsuccessful.
            let tagIDs = try importOneBatch(tagsBatch, tagIDs: tagToDeleteIDs,
                                            isLastBatch: batchNumber == numBatches - 1)
            tagToDeleteIDs = tagIDs
        }
    }
    
    /**
     Imports one batch of tags, creating managed objects from the new data, on a private queue.

     Without a context, the tags are imported on a context of this method's own, which is saved
     and then reset to clean up the cache and lower the memory footprint. A caller which is
     already importing objects referring to these tags lends its context instead, and then owns
     the save and the reset.

     NSManagedObjectContext.performAndWait doesn't rethrow so this function
     catches throws within the closure and uses a return value to indicate
     whether the import is successful.

     tagIDs is nil or contains the IDs of tags to delete.
     isLastBatch is true when all tags of the server were given: the remaining ones are then deleted.
    */
    public func importOneBatch(_ tagsBatch: [TagGetInfo], tagIDs: Set<Int32>?, isLastBatch: Bool = false,
                               inContext taskContext: NSManagedObjectContext? = nil) throws(PwgKitError) -> Set<Int32> {

        // A caller which is already importing objects referring to these tags lends its own
        // context, so that both imports are performed by the same context: a tag created here
        // is then seen immediately by the caller, and the two reach the store as a single save
        // instead of conflicting with each other.
        /// A context of our own is saved and reset below; a lent one is not, since its content
        /// belongs to the caller and resetting it would discard the work in progress.
        let ownsContext = taskContext == nil
        let bckgContext = taskContext ?? DataController.shared.newTaskContext(autoMergingChanges: false)

        // Runs on the URLSession's delegate queue
        // so it won’t block the main thread.
        /// performAndWait() is reentrant, so a caller already running on the queue of the lent
        /// context may call this method from inside its own perform block.
        /// The IDs of tags to delete are returned by the closure rather than collected
        /// in a variable captured by it, which the closure could not mutate safely.
        do {
            return try bckgContext.performAndWait { () throws -> Set<Int32> in
                var tagToDeleteIDs = Set<Int32>()

                // Get current server object
                guard let server = try? ServerProvider().getCurrentServer(inContext: bckgContext)
                else {
                    #if DEBUG
                    debugPrint(PwgKitError.tagCreationError.localizedDescription)
                    #endif
                    return tagToDeleteIDs
                }
                
                // Retrieve tags in persistent store
                let fetchRequest = Tag.fetchRequest()
                fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Tag.name), ascending: true,
                                                                 selector: #selector(NSString.localizedCaseInsensitiveCompare(_:)))]
                
                // Look for tags belonging to the currently active server
                fetchRequest.predicate = NSPredicate(format: "server.path == %@", server.path)
                fetchRequest.returnsObjectsAsFaults = false
                fetchRequest.shouldRefreshRefetchedObjects = true
                
                // Perform the fetch.
                let cachedTags:[Tag] = try bckgContext.fetch(fetchRequest)
                
                // Index the tags by ID, after merging the copies created by former versions
                /// The tags created below are added to the index because a tag is given several times
                /// when it is carried by several images of the same batch.
                var tagsByID = Self.mergeCopies(of: cachedTags, inContext: bckgContext)
                
                // Initialise set of tag IDs during the first iteration
                if tagIDs == nil {
                    // Store IDs of present list of tags
                    tagToDeleteIDs = Set(tagsByID.keys)
                } else {
                    // Resume IDs of tags to delete
                    tagToDeleteIDs = tagIDs ?? Set<Int32>()
                }
                
                // Loop over new tags
                for tagData in tagsBatch {
                    
                    // Is this tag already in cache?
                    guard let ID = tagData.id?.int32Value else { continue }
                    if let cachedTag = tagsByID[ID] {
                        // Update the tag's properties using the raw data
                        try cachedTag.update(with: tagData, server: server)
                        
                        // Do not delete this tag during the last iteration of the import
                        tagToDeleteIDs.remove(ID)
                    }
                    else {
                        // Create a Tag managed object on the private queue context.
                        let tag = Tag(context: bckgContext)
                        
                        // Populate the Tag's properties using the raw data.
                        do {
                            try tag.update(with: tagData, server: server)
                            tagsByID[ID] = tag
                        }
                        catch {
                            // Delete invalid Tag from the private queue context.
                            bckgContext.delete(tag)
                            throw error
                        }
                    }
                }
                
                // Delete remaining tags if this is the last iteration
                if isLastBatch,
                   tagToDeleteIDs.isEmpty == false {
                    // Delete tags
                    let tagToDelete = tagToDeleteIDs.compactMap({ tagsByID[$0] })
                    tagToDelete.forEach { tag in
                        #if DEBUG
                        debugPrint("••> delete tag with ID:\(tag.pwgID) and name:\(tag.name)")
                        #endif
                        bckgContext.delete(tag)
                    }
                }
                
                // Save all insertions from the context to the store.
                /// A lent context is saved and reset by its owner.
                if ownsContext {
                    bckgContext.saveIfNeeded()

                    // Reset the taskContext to free the cache and lower the memory footprint.
                    bckgContext.reset()
                }

                return tagToDeleteIDs
            }
        }
        catch let error as PwgKitError { throw error }
        catch let error as NSError { throw PwgKitError.CoreDataError(innerError: error)}
        catch let error { throw PwgKitError.otherError(innerError: error) }
    }
    
    /**
     Returns the given tags by ID, all belonging to the same server. When several tags have the same ID,
     one is kept to which the images and uploads of the others are given, and the others are deleted.
     
     Before version 4.6, a tag which was not in cache was created as many times as there were images
     carrying it in the batch being imported. Must be called on the queue of the context.
     */
    private static func mergeCopies(of cachedTags: [Tag], inContext taskContext: NSManagedObjectContext) -> [Int32 : Tag] {
        return Dictionary(grouping: cachedTags, by: { $0.pwgID }).compactMapValues { copies in
            guard copies.count > 1 else { return copies.first }
            
            // Keep the tag whose number of images is known
            /// The oldest one otherwise, so that imports running at the same time keep the same tag.
            let sortedCopies = copies.map({ (tag: $0, uri: $0.objectID.uriRepresentation().absoluteString) })
                .sorted { first, second in
                    let isFirstKnown = first.tag.numberOfImagesUnderTag != Int64.max
                    let isSecondKnown = second.tag.numberOfImagesUnderTag != Int64.max
                    if isFirstKnown != isSecondKnown { return isFirstKnown }
                    return first.uri.compare(second.uri, options: .numeric) == .orderedAscending
                }
                .map(\.tag)
            guard let keptTag = sortedCopies.first else { return nil }
            
            for copy in sortedCopies.dropFirst() {
                if let images = copy.images, images.isEmpty == false {
                    keptTag.addToImages(images)
                    copy.removeFromImages(images)
                }
                if let uploads = copy.uploads, uploads.isEmpty == false {
                    keptTag.addToUploads(uploads)
                    copy.removeFromUploads(uploads)
                }
                // Remove it at once from the tags of the server, with which the images are then updated
                copy.server = nil
                taskContext.delete(copy)
            }
            return keptTag
        }
    }
    
    
    // MARK: - Get Tags with set of IDs
    /**
     Get all Tag instances of the current server matching the list of tag IDs
    */
    /// The tags returned belong to taskContext: they may only be used on its queue.
    public func getTags(withIDs tagIds: String, taskContext: NSManagedObjectContext) throws -> Set<Tag> {
        return try taskContext.performAndWait {
            // Retrieve tags in persistent store
            let fetchRequest = Tag.fetchRequest()
            fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Tag.name), ascending: true)]
            
            // Look for tags belonging to the currently active server
            fetchRequest.predicate = NSPredicate(format: "server.path == %@", ServerVars.shared.serverPath)
            fetchRequest.returnsObjectsAsFaults = false
            fetchRequest.shouldRefreshRefetchedObjects = true
            
            // Tag selection
            let cachedTags:[Tag] = try taskContext.fetch(fetchRequest)
            let listOfIds = tagIds.components(separatedBy: ",").compactMap({ Int32($0) })
            return Set(cachedTags.filter({ listOfIds.contains($0.pwgID)}))
        }
    }
    
    
    // MARK: - Clear Tags
    /**
        Return number of tags of a server stored in cache
     */
    public func getObjectCount(of server: Server, inContext taskContext: NSManagedObjectContext) -> Int64 {

        // Create a fetch request for the Tag entity
        let fetchRequest = NSFetchRequest<NSNumber>(entityName: "Tag")
        fetchRequest.resultType = .countResultType
        
        // Select tags of the server only (see ImageProvider for the choice of the predicate)
        fetchRequest.predicate = NSPredicate(format: "server == %@", server)

        // Fetch number of objects
        do {
            let countResult = try taskContext.fetch(fetchRequest)
            return countResult.first!.int64Value
        }
        catch let error {
            #if DEBUG
            debugPrint("••> Tag count not fetched: \(error.localizedDescription)")
            #endif
        }
        return Int64.zero
    }
        
    /**
     Clears all Core Data tag entries of the current server.
    */
    public func clearAll() {
        
        // Create a fetch request for the Tag entity
        let fetchRequest = Tag.fetchRequest()

        // Select tags of the current server only
        fetchRequest.predicate = NSPredicate(format: "server.path == %@", ServerVars.shared.serverPath)

        // Create batch delete request
        let batchDeleteRequest = NSBatchDeleteRequest(fetchRequest: fetchRequest as! NSFetchRequest<any NSFetchRequestResult>)

        // Execute batch delete request
        let bckgContext = DataController.shared.newTaskContext()
        try? bckgContext.executeAndMergeChanges(using: batchDeleteRequest)
    }
}
