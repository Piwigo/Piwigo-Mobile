//
//  ImageProvider.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 12/09/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//

import CoreData
import Foundation
import PwgKit

/// Unchecked because of userDidCancelSearch, whose storage is guarded by a lock.
public final class ImageProvider: @unchecked Sendable {
    
    public init() {}    // To make this class public
    
    // MARK: - Fetch Request
    func fetchRequestOfImage(inContext taskContext: NSManagedObjectContext,
                             withIds imageIds: Set<Int64>) -> NSFetchRequest<Image> {
        let fetchRequest = Image.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Image.pwgID), ascending: true)]
        
        // Select images:
        /// — of the current server
        /// — having an ID matching one of the given image IDs
        var andPredicates = [NSPredicate]()
        andPredicates.append(NSPredicate(format: "pwgID IN %@", Array(imageIds)))
        andPredicates.append(NSPredicate(format: "server.path == %@", ServerVars.shared.serverPath))
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
        fetchRequest.returnsObjectsAsFaults = false
        fetchRequest.shouldRefreshRefetchedObjects = true
        return fetchRequest
    }

    
    // MARK: - Get Images
    /**
     Selects the images of the current user account, written so that SQLite can use the indexes starting with the server:
     — the server is compared by object: with "server.path", SQLite joins the table of servers and reads the whole table of images;
     — the user is matched in a subquery: with "ANY users.username", the join with the users drives the query
       and reads every image of the user, whatever the other conditions.
     On an iPad Pro 2018 with 40,000 images, the photos of the map were selected by reading 224 pages of 4 KB instead of 23,800.
     Selects no image when the server is not in cache.
     */
    public func accountPredicate(inContext taskContext: NSManagedObjectContext) -> NSPredicate {
        return taskContext.performAndWait { () -> NSPredicate in
            let serverRequest = NSFetchRequest<NSManagedObjectID>(entityName: "Server")
            serverRequest.resultType = .managedObjectIDResultType
            serverRequest.predicate = NSPredicate(format: "path == %@", ServerVars.shared.serverPath)
            serverRequest.fetchLimit = 1
            guard let serverID = (try? taskContext.fetch(serverRequest))?.first
            else { return NSPredicate(value: false) }
            return NSPredicate(format: "server == %@ AND SUBQUERY(users, $user, $user.username == %@).@count > 0",
                               serverID, ServerVars.shared.username)
        }
    }

    /**
     Selects the images of an album of the current user account.
     The cache keeps a copy of each album per user account, and an image is linked to the copies of all accounts:
     the ID of the album and the account must be matched by the same copy, hence the subquery. With two "ANY" conditions,
     an image removed from the album of an account remains selected as long as the album of another account contains it.
     — the first condition is redundant but lets SQLite start from the images of the album instead of reading all images.
     */
    public func albumPredicate(forAlbumWithID albumID: Int32) -> NSPredicate {
        return NSPredicate(format: """
            ANY albums.pwgID == %d AND SUBQUERY(albums, $album, $album.pwgID == %d \
            AND $album.user.username == %@ AND $album.user.server.path == %@).@count > 0
            """, albumID, albumID, ServerVars.shared.username, ServerVars.shared.serverPath)
    }

    /// Number of images of a server in cache
    public func getObjectCount(of server: Server, inContext taskContext: NSManagedObjectContext) -> Int64 {

        // Create a fetch request for the Image entity
        let fetchRequest = NSFetchRequest<NSNumber>(entityName: "Image")
        fetchRequest.resultType = .countResultType
        
        // Select images of the server
        /// With the server object, only the index of the relationship is read. With "server.path", SQLite reads
        /// the whole table of images: 98 MB and 2 to 3 s on an iPad Pro 2018.
        fetchRequest.predicate = NSPredicate(format: "server == %@", server)

        // Fetch number of objects
        do {
            let countResult = try taskContext.fetch(fetchRequest)
            return countResult.first!.int64Value
        }
        catch let error {
            #if DEBUG
            debugPrint("••> Could not fetch image count, \(error.localizedDescription)")
            #endif
        }
        return Int64.zero
    }
        
    public func getImages(inContext taskContext: NSManagedObjectContext,
                          withIds imageIds: Set<Int64>) throws -> Set<Image> {
        
        // Retrieve image objects
        try taskContext.performAndWait {
            
            // Create a fetch request for the Album entity
            let fetchRequest = fetchRequestOfImage(inContext: taskContext, withIds: imageIds)
            
            // Return the Image entities if possible
            do {
                let images = try taskContext.fetch(fetchRequest)
                return Set(images)
            }
            catch let error as PwgKitError {
                throw error
            }
            catch let error {
                throw PwgKitError.otherError(innerError: error)
            }
        }
    }
    
//    public func getPropertiesOfImage(withID imageID: Int64,
//                                     inContext taskContext: NSManagedObjectContext) throws(PwgKitError) -> ImageProperties?
//    {
//        var imageProperties: ImageProperties? = nil
//        do {
//            try taskContext.performAndWait { () throws -> Void in
//
//                // Create a fetch request for the Album entity
//                let fetchRequest = fetchRequestOfImage(inContext: taskContext, withIds: [imageID])
//
//                // Return the Image entities if possible
//                let images = try taskContext.fetch(fetchRequest)
//                guard let image = images.first
//                else { throw PwgKitError.imageNotFound }
//
//                imageProperties = image.getProperties()
//            }
//        }
//        catch let error as PwgKitError { throw error }
//        catch let error as NSError { throw PwgKitError.CoreDataError(innerError: error)}
//        catch let error { throw PwgKitError.otherError(innerError: error) }
//
//        return imageProperties
//    }
    
    
    // MARK: - Import Images
    /**
     Imports uploaded image data into Core Data.
     */
    public func didUploadImage(_ imageData: ImageGetInfo, inAlbumId albumId: Int32) async {
        // Import the image data into Core Data.
        // The provided sort option will not change the rankManual/rankRandom values of Int64.min
        /// The number of images of the album is not incremented here: it is adopted as a whole from
        /// the count returned by the server when the lounge is emptied, see emptyLounge().
        try? await self.importImages([imageData], inAlbum: albumId, sort: .albumDefault)
        Self.didAddImages()
    }
    
    /**
     Requests the background task fetching the details of the images in cache.
     To be called after importing images uploaded by the user, not before: the background task might otherwise conclude that no image misses details.
     */
    public static func didAddImages() {
        // Already requested?
        if CacheVars.shared.shouldFetchImageDetails { return }
        CacheVars.shared.shouldFetchImageDetails = true
        NotificationCenter.default.post(name: .pwgShouldFetchImageDetails, object: nil)
    }
    
    /**
     Imports a JSON dictionary into the Core Data store on a private queue,
     processing the record in batches to avoid a high memory footprint.
     */
    /// Set from the main thread while a search is imported in the background.
    public var userDidCancelSearch: Bool {
        get {
            cancelLock.lock(); defer { cancelLock.unlock() }
            return _userDidCancelSearch
        }
        set {
            cancelLock.lock(); defer { cancelLock.unlock() }
            _userDidCancelSearch = newValue
        }
    }
    private let cancelLock = NSLock()
    private var _userDidCancelSearch = false
    private let batchSize = 25
    public func importImages(_ imageArray: [ImageGetInfo], inAlbum albumId: Int32,
                             sort: pwgImageSort, fromRank rank: Int64 = Int64.min) async throws(PwgKitError) {
        _ = try await importImages(imageArray, inAlbumWithID: albumId, sort: sort, fromRank: rank)
    }

    /**
     Imports images returned for several albums, e.g. by the background task listing the images
     of the albums not displayed yet. Each image is linked to the cached albums it belongs to.

     This import only adds images and album links: the images of an album which are not returned
     are not removed from it, because the images of an album may be returned on another page.
     The ranks are not modified because the images are not sorted in album order.
     Returns the number of images which were not in cache.
     */
    @discardableResult
    public func importImagesOfSeveralAlbums(_ imageArray: [ImageGetInfo]) async throws(PwgKitError) -> Int {
        guard imageArray.isEmpty == false else { return 0 }
        return try await importImages(imageArray, inAlbumWithID: nil, sort: .idAscending, fromRank: Int64.min)
    }

    /**
     Updates the details of images already in cache, with the data returned by pwg.images.getList when
     requesting pwgImagesGetListContent.details. The properties which are not requested (title, dates,
     URLs, etc.) are not modified, whereas importImages() would erase them. The images which are not
     in cache are ignored because their title, dates and URLs are unknown.
     Returns the number of images found in cache.
     */
    @discardableResult
    public func importDetails(_ imageArray: [ImageGetInfo]) async throws(PwgKitError) -> Int {
        var nberOfImages = 0
        for batchStart in stride(from: 0, to: imageArray.count, by: batchSize) {
            // Stop between two batches when the task is cancelled, the next run resumes with the remaining images
            if Task.isCancelled { break }
            
            let batch = Array(imageArray[batchStart..<min(batchStart + batchSize, imageArray.count)])
            let bckgContext = DataController.shared.newTaskContext(autoMergingChanges: false)
            do {
                nberOfImages += try await bckgContext.perform { () throws -> Int in
                    let count = try Self.updateDetails(batch, inContext: bckgContext)
                    bckgContext.saveIfNeeded()
                    bckgContext.reset()
                    return count
                }
            }
            catch let error as PwgKitError { throw error }
            catch let error as NSError { throw PwgKitError.CoreDataError(innerError: error) }
            catch let error { throw PwgKitError.otherError(innerError: error) }
            
            // Save cached data in the main thread
            Task { @MainActor in
                DataController.shared.mainContext.saveIfNeeded()
            }
        }
        return nberOfImages
    }
    
    /// Updates the details of the images found in cache without saving the context.
    /// Must be called on the queue of the context.
    static func updateDetails(_ imagesBatch: [ImageGetInfo], inContext taskContext: NSManagedObjectContext) throws -> Int {
        // Get current user object and albums of the user by ID
        let user = try UserProvider().getCurrentUser(inContext: taskContext)
        let albumsByID = Dictionary((user.albums ?? []).map({ ($0.pwgID, $0) }),
                                    uniquingKeysWith: { first, _ in first })
        
        // Import tags which are not yet in cache, with the same context so that they are seen below
        _ = try TagProvider().importOneBatch(imagesBatch.flatMap({ $0.tags ?? [] }), tagIDs: Set<Int32>(),
                                             inContext: taskContext)
        
        // Retrieve images in cache
        let fetchRequest = ImageProvider().fetchRequestOfImage(inContext: taskContext,
                                                               withIds: Set(imagesBatch.compactMap({ $0.id })))
        let imagesByID = Dictionary(try taskContext.fetch(fetchRequest).map({ ($0.pwgID, $0) }),
                                    uniquingKeysWith: { first, _ in first })
        
        // Update images
        var nberOfImages = 0
        for imageData in imagesBatch {
            guard let ID = imageData.id, let image = imagesByID[ID] else { continue }
            let albums = Set((imageData.categories ?? []).compactMap({ $0.id }).compactMap({ albumsByID[$0] }))
            image.updateDetails(with: imageData, user: user, albums: albums)
            nberOfImages += 1
        }
        return nberOfImages
    }

    /// Returns the number of images which were not in cache
    private func importImages(_ imageArray: [ImageGetInfo], inAlbumWithID albumId: Int32?,
                              sort: pwgImageSort, fromRank rank: Int64) async throws(PwgKitError) -> Int {
        // We shall perform at least one import in case where
        // the user did delete all images
        guard imageArray.isEmpty == false
        else {
            return try await importOneBatch([ImageGetInfo](), inAlbum: albumId, sort: sort)
        }
        
        // Process records in batches to avoid a high memory footprint.
        let count = imageArray.count
        
        // Determine the total number of batches.
        var numBatches = count / batchSize
        numBatches += count % batchSize > 0 ? 1 : 0
        
        // Loop over the batches
        var nberOfNewImages = 0
        for batchNumber in 0 ..< numBatches {
            // Stop importing images if user cancelled the search
            if userDidCancelSearch { break }
            
            // Determine the range for this batch.
            let batchStart = batchNumber * batchSize
            let batchEnd = batchStart + min(batchSize, count - batchNumber * batchSize)
            let range = batchStart..<batchEnd
            
            // Create a batch for this range from the decoded JSON.
            let imagesBatch = Array(imageArray[range])
            
            // Stop the entire import if any batch is unsuccessful.
            let startRank = rank + Int64(batchStart)
            nberOfNewImages += try await importOneBatch(imagesBatch, inAlbum: albumId,
                                                        sort: sort, fromRank: startRank)
        }
        return nberOfNewImages
    }
    
    /**
     Imports one batch of images, creating managed objects from the new data,
     and saving them to the persistent store, on a private queue. After saving,
     resets the context to clean up the cache and lower the memory footprint.
     
     This function catches throws within the closure and uses a return value
     to indicate whether the import is successful.
     Returns the number of images which were not in cache.
     */
    private func importOneBatch(_ imagesBatch: [ImageGetInfo], inAlbum albumId: Int32?,
                                sort: pwgImageSort, fromRank startRank: Int64 = Int64.min) async throws(PwgKitError) -> Int {
        
        // Get background context
        /// This context is dropped when the import returns: it has no reason to merge the saves
        /// of the other imports running at the same time.
        let bckgContext = DataController.shared.newTaskContext(autoMergingChanges: false)

        // Copied locally so that the closure below does not capture self
        let userDidCancelSearch = self.userDidCancelSearch

        // The asynchronous variant of perform() suspends this task instead of
        // blocking the thread it runs on. performAndWait() would park a thread of
        // the cooperative pool for the whole import, starving the other tasks and
        // actors (e.g. the ImageDownloader would not serve any thumbnail).
        do {
            return try await bckgContext.perform { () throws -> Int in
                
                // Get current user object (should exist at this stage)
                let user = try UserProvider().getCurrentUser(inContext: bckgContext)
                
                // Albums of the user by ID
                let albumsByID = Dictionary((user.albums ?? []).map({ ($0.pwgID, $0) }),
                                            uniquingKeysWith: { first, _ in first })

                // Get album of selected ID (should exist at this stage)
                /// No album is selected when importing the images of several albums,
                /// each image is then linked to the albums it belongs to.
                var selectedAlbums = Set<Album>()
                if let albumId {
                    guard let album = albumsByID[albumId]
                    else { throw PwgKitError.albumCreationError }
                    selectedAlbums.insert(album)
                }

                // Import tags which are not yet in cache
                /// The tags are imported by this context so that update(with:sort:rank:user:albums:)
                /// below sees the ones created here — a separate context would only have published
                /// them after this block returns — and so that they are saved with the images.
                let imageTags = imagesBatch.compactMap({$0.tags}).reduce([],+)
                _ = try TagProvider().importOneBatch(imageTags, tagIDs: Set<Int32>(),
                                                     inContext: bckgContext)
                
                // Get favorite album (create it if necessary)
                let favAlbum = try AlbumProvider().getOrCreateAlbum(withID: pwgSmartAlbum.favorites.rawValue,
                                                                    inContext: bckgContext)
                
                // Prepare fetch request selecting images:
                /// — of the current server
                /// — having an ID matching one of the given image IDs
                let imageIds = Set(imagesBatch.compactMap({$0.id}))
                let fetchRequest = Image.fetchRequest()
                fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Image.pwgID), ascending: true)]
                var andPredicates = [NSPredicate]()
                andPredicates.append(NSPredicate(format: "pwgID IN %@", Array(imageIds)))
                andPredicates.append(NSPredicate(format: "server.path == %@", ServerVars.shared.serverPath))
                fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
                fetchRequest.returnsObjectsAsFaults = false
                fetchRequest.shouldRefreshRefetchedObjects = true
                
                // Loop over new images
                let cachedImages:[Image] = try bckgContext.fetch(fetchRequest)
                var rank = startRank
                var nberOfNewImages = 0
                for imageData in imagesBatch {
                    
                    // Stop importing images if user cancelled the search
                    if userDidCancelSearch {
                        break
                    }
                    
                    // Check that this image belongs at least to the current album
                    var albums = selectedAlbums
                    if let albumIds = imageData.categories?.compactMap({$0.id}) {
                        albums.formUnion(albumIds.compactMap({ albumsByID[$0] }))
                    }

                    // Skip images belonging to no cached album of the user
                    /// Only possible when importing the images of several albums.
                    if albums.isEmpty {
                        continue
                    }

                    // Check whether this image is a favorite
                    /// (available since version 13.0.0 of the Piwigo server)
                    if let isFavorite = imageData.isFavorite, isFavorite {
                        albums.insert(favAlbum)
                    }
                    
                    // Rank of image in album
                    rank = startRank == Int64.min ? Int64.min : rank + 1
                    
                    // Index of this new image in cache
                    guard let ID = imageData.id else { continue }
                    if let index = cachedImages.firstIndex(where: { $0.pwgID == ID }) {
                        // Update the image's properties using the raw data
                        do {
                            // The current user will be added so that we know which images
                            // are accessible to that user.
                            try cachedImages[index].update(with: imageData,
                                                           sort: sort, rank: rank,
                                                           user: user, albums: albums)
                        }
                        catch let error as PwgKitError {
                            // Could not perform the update
                            throw error
                        }
                        catch let error {
                            throw PwgKitError.otherError(innerError: error)
                        }
                    }
                    else {
                        // Create a Sizes managed object on the private queue context.
                        let sizes = Sizes(context: bckgContext)
                        
                        // Create an Image managed object on the private queue context.
                        let image = Image(context: bckgContext)
                        
                        // Populate the Image's properties using the raw data.
                        image.sizes = sizes
                        do {
                            try image.update(with: imageData,
                                             sort:sort, rank: rank,
                                             user: user, albums: albums)
                            nberOfNewImages += 1
                        }
                        catch let error as PwgKitError {
                            // Delete invalid Image from the private queue context.
                            bckgContext.delete(image)
                            throw error
                        }
                        catch {
                            // Delete invalid Image from the private queue context.
                            bckgContext.delete(image)
                            throw PwgKitError.otherError(innerError: error)
                        }
                    }
                }
                
                // Save all insertions from the context to the store.
                bckgContext.saveIfNeeded()
                
                // Reset the taskContext to free the cache and lower the memory footprint.
                bckgContext.reset()
                
                // Save cached data in the main thread
                Task { @MainActor in
                    DataController.shared.mainContext.saveIfNeeded()
                }
                return nberOfNewImages
            }
        }
        catch let error as PwgKitError { throw error }
        catch let error as NSError { throw PwgKitError.CoreDataError(innerError: error)}
        catch let error { throw PwgKitError.otherError(innerError: error) }
    }
    
    
    // MARK: - Images Missing Details
    /**
     Returns the IDs of the images of the current user whose details should be fetched
     with pwg.images.getInfo or pwg.images.getList, in the order in which they should be fetched.
     Unknown:
     — the images whose details are unknown (file size unknown) belonging to the recently
       visited albums, the most recent album first, then to their parent albums,
     — the other images whose details are unknown.
     Outdated:
     — the images whose details were fetched before the given age, the oldest first.
     At most limit IDs are returned in total: the queries stop as soon as enough images are collected.
     */
    public func getIDsOfImagesMissingDetails(refreshingDetailsOlderThan maxAge: TimeInterval, limit: Int,
                                             inContext taskContext: NSManagedObjectContext) -> (unknown: [Int64], outdated: [Int64]) {
        return taskContext.performAndWait { () -> (unknown: [Int64], outdated: [Int64]) in
            let serverPath = ServerVars.shared.serverPath
            let username = ServerVars.shared.username

            // Albums of the current user
            let albumRequest = Album.fetchRequest()
            albumRequest.predicate = NSPredicate(format: "user.server.path == %@ AND user.username == %@ AND pwgID > 0",
                                                 serverPath, username)
            let albums = (try? taskContext.fetch(albumRequest)) ?? []
            let upperIdsByID = Dictionary(albums.map({ ($0.pwgID, $0.upperIds) }), uniquingKeysWith: { first, _ in first })
            let objectIDByID = Dictionary(albums.map({ ($0.pwgID, $0.objectID) }), uniquingKeysWith: { first, _ in first })

            // Recently visited albums and their parents
            let recentIDs = CacheVars.shared.recentCategories.components(separatedBy: ",").compactMap({ Int32($0) })
            let priorityAlbumIDs = Self.priorityAlbums(recentIDs: recentIDs, upperIdsByID: upperIdsByID)

            // Collect the IDs once, in order of priority
            var orderedIDs = [Int64]()
            var collectedIDs = Set<Int64>()
            func append(_ ids: [Int64]) {
                for id in ids where orderedIDs.count < limit && collectedIDs.insert(id).inserted {
                    orderedIDs.append(id)
                }
            }

            // IDs of the images of the user matching a predicate
            /// The account predicate lets SQLite use the indexes byFileSizeIndex and byServerDateGetInfosIndex
            let account = accountPredicate(inContext: taskContext)
            func imageIDs(matching predicate: NSPredicate, sortedBy key: String) -> [Int64] {
                guard orderedIDs.count < limit else { return [] }
                let request = NSFetchRequest<NSDictionary>(entityName: "Image")
                request.resultType = .dictionaryResultType
                request.propertiesToFetch = [#keyPath(Image.pwgID)]
                request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [account, predicate])
                request.sortDescriptors = [NSSortDescriptor(key: key, ascending: true)]
                // The images still needed (limit - collected) plus the images already collected,
                // which may be returned again and must not use up the limit
                request.fetchLimit = limit
                let results = (try? taskContext.fetch(request)) ?? []
                return results.compactMap({ ($0[#keyPath(Image.pwgID)] as? NSNumber)?.int64Value })
            }

            let unknown = NSPredicate(format: "fileSize == 0")
            for albumID in priorityAlbumIDs {
                guard let objectID = objectIDByID[albumID] else { continue }
                let inAlbum = NSPredicate(format: "ANY albums == %@", objectID)
                append(imageIDs(matching: NSCompoundPredicate(andPredicateWithSubpredicates: [unknown, inAlbum]),
                                sortedBy: #keyPath(Image.pwgID)))
            }
            append(imageIDs(matching: unknown, sortedBy: #keyPath(Image.pwgID)))
            let nberOfUnknown = orderedIDs.count

            let oldestDate = Date(timeIntervalSinceNow: -maxAge) as NSDate
            append(imageIDs(matching: NSPredicate(format: "fileSize != 0 AND dateGetInfos < %@", oldestDate),
                            sortedBy: #keyPath(Image.dateGetInfos)))
            return (Array(orderedIDs.prefix(nberOfUnknown)), Array(orderedIDs.dropFirst(nberOfUnknown)))
        }
    }

    /// Returns whether images of the current user have unknown details (file size unknown).
    /// The images with the given IDs are ignored: they are those whose details were just
    /// requested, e.g. images deleted from the server since, which may never get details.
    public func hasImagesMissingDetails(ignoring imageIDs: Set<Int64>,
                                        inContext taskContext: NSManagedObjectContext) -> Bool {
        return taskContext.performAndWait { () -> Bool in
            let request = NSFetchRequest<NSManagedObjectID>(entityName: "Image")
            request.resultType = .managedObjectIDResultType
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "server.path == %@", ServerVars.shared.serverPath),
                NSPredicate(format: "ANY users.username == %@", ServerVars.shared.username),
                NSPredicate(format: "fileSize == 0"),
                NSPredicate(format: "NOT (pwgID IN %@)", Array(imageIDs))
            ])
            request.fetchLimit = 1
            // Check again later if the images could not be fetched
            guard let results = try? taskContext.fetch(request) else { return true }
            return results.isEmpty == false
        }
    }

    /// The recently visited albums, the most recent first, followed by their parent albums,
    /// the closest parents first. Albums which are not in cache are ignored.
    static func priorityAlbums(recentIDs: [Int32], upperIdsByID: [Int32: String]) -> [Int32] {
        var albumIDs = [Int32]()
        var collectedIDs = Set<Int32>()
        for albumID in recentIDs where upperIdsByID[albumID] != nil && collectedIDs.insert(albumID).inserted {
            albumIDs.append(albumID)
        }
        for albumID in recentIDs {
            guard let upperIds = upperIdsByID[albumID] else { continue }
            let parentIDs = upperIds.components(separatedBy: ",").compactMap({ Int32($0) }).reversed()
            for parentID in parentIDs where parentID != albumID && upperIdsByID[parentID] != nil
                && collectedIDs.insert(parentID).inserted {
                albumIDs.append(parentID)
            }
        }
        return albumIDs
    }


    // MARK: - Clear Images
    // Purge cache from orphaned images
    public func purgeOrphans() {
        
        // Retrieve images in persistent store
        let fetchRequest = Image.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Image.pwgID), ascending: true)]
        
        // Select images of the current account not belonging to an album
        /// With the account predicate, only the index of the server is read (400 pages instead of 24,000 for 40,000 images)
        let bckgContext = DataController.shared.newTaskContext()
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            accountPredicate(inContext: bckgContext),
            NSPredicate(format: "albums.@count == 0")
        ])
        
        // Create batch delete request
        let batchDeleteRequest = NSBatchDeleteRequest(fetchRequest: fetchRequest as! NSFetchRequest<any NSFetchRequestResult>)

        // Execute batch delete request
        try? bckgContext.executeAndMergeChanges(using: batchDeleteRequest)
    }
        
    // Clear cached Core Data image entry
    public func clearAll() {
        
        // Retrieve images in persistent store
        let fetchRequest = Image.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Image.pwgID), ascending: true)]
        
        // Select images of the current server
        fetchRequest.predicate = NSPredicate(format: "server.path == %@", ServerVars.shared.serverPath)

        // Create batch delete request
        let batchDeleteRequest = NSBatchDeleteRequest(fetchRequest: fetchRequest as! NSFetchRequest<any NSFetchRequestResult>)

        // Execute batch delete request
        let bckgContext = DataController.shared.newTaskContext()
        try? bckgContext.executeAndMergeChanges(using: batchDeleteRequest)
    }
}
