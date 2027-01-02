//
//  AlbumProvider.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 10/09/2022.
//  © 2022—2027 Pigolabs
//

import CoreData
import Foundation
import PwgKit

public final class AlbumProvider: Sendable {
        
    public init() {}    // To make this class public

    // MARK: - Fetch Request
    fileprivate static func fetchRequestOfAlbum(withID pwgID: Int32,
                                                ofUser username: String = ServerVars.shared.username,
                                                onServerAtPath serverPath: String = ServerVars.shared.serverPath) -> NSFetchRequest<Album> {
        // Create a fetch request sorted by ID
        let fetchRequest = Album.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Album.pwgID), ascending: true)]
        
        // Select album:
        /// — from the current server which is accessible to the current user
        /// — whose ID is the ID of the displayed album
        var andPredicates = [NSPredicate]()
        andPredicates.append(NSPredicate(format: "user.server.path == %@", serverPath))
        andPredicates.append(NSPredicate(format: "user.username == %@", username))
        andPredicates.append(NSPredicate(format: "pwgID == %i", pwgID))
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
        fetchRequest.returnsObjectsAsFaults = false
        fetchRequest.shouldRefreshRefetchedObjects = true
        fetchRequest.fetchLimit = 1
        return fetchRequest
    }
    
    
    // MARK: - Create/Get Album of Current User
    /// Returns the requested album of the current user if it exists in the persistent store.
    /// Unlike getOrCreateAlbum(withID:name:inContext:),
    /// this method never creates smart albums and never saves the context,
    /// so it can be called while a snapshot is being applied to a diffable data source
    /// without triggering a nested apply.
    public func getAlbum(withID pwgID: Int32,
                         inContext taskContext: NSManagedObjectContext) -> Album? {
        // Synchronous execution
        return taskContext.performAndWait { () -> Album? in
            let fetchRequest = Self.fetchRequestOfAlbum(withID: pwgID)
            return try? taskContext.fetch(fetchRequest).first
        }
    }
    
    public func getProperties(ofAlbumWithID pwgID: Int32,
                              inContext taskContext: NSManagedObjectContext) -> AlbumProperties? {
        // Synchronous execution
        /// The properties must be extracted inside the block: the Album returned by getAlbum()
        /// must not be touched once performAndWait() has returned, i.e. on the calling thread.
        return taskContext.performAndWait { () -> AlbumProperties? in
            return getAlbum(withID: pwgID, inContext: taskContext)?.getProperties()
        }
    }
    
    public func getOrCreateAlbum(withID pwgID: Int32, name: String = "",
                                 inContext taskContext: NSManagedObjectContext) throws(PwgKitError) -> Album {
        // Do {} below is used to allow typed throws
        do {
            // Synchronous execution
            return try taskContext.performAndWait { () -> Album in
                // Create a fetch request for the Album entity
                let fetchRequest = Self.fetchRequestOfAlbum(withID: pwgID)
                
                // Return the album if is exists
                let album = try taskContext.fetch(fetchRequest).first
                if let album { return album }
                
                // Create a smart Album on the current queue context if needed
                if pwgID <= 0 {     // We should not create standard albums manually
                    let newAlbum = Album(context: taskContext)
                    do {
                        let smartAlbum = CategoryGetInfo(withId: pwgID, albumName: name)
                        let user = try UserProvider().getCurrentUser(inContext: taskContext)
                        let userURIstr = user.objectID.uriRepresentation().absoluteString
                        try newAlbum.update(with: smartAlbum, userURIstr: userURIstr)
                    }
                    catch {
                        taskContext.delete(newAlbum)
                        throw error
                    }
                    taskContext.saveIfNeeded()
                    return newAlbum
                }
                
                // The album does not exist!
                // Will select the default album or root album
                throw PwgKitError.albumNotFound
            }
        }
        catch let error as PwgKitError { throw error }
        catch let error as NSError { throw PwgKitError.CoreDataError(innerError: error)}
        catch { throw PwgKitError.otherError(innerError: error) }
    }
    
    public func getOrCreateProperties(ofAlbumWithID pwgID: Int32, name: String = "",
                                      inContext taskContext: NSManagedObjectContext) throws(PwgKitError) -> AlbumProperties {
        // Do {} below is used to allow typed throws
        do {
            // Synchronous execution
            /// The properties must be extracted inside the block: the Album returned by getOrCreateAlbum()
            /// must not be touched once performAndWait() has returned, i.e. on the calling thread.
            return try taskContext.performAndWait { () -> AlbumProperties in
                return try getOrCreateAlbum(withID: pwgID, name: name, inContext: taskContext).getProperties()
            }
        }
        catch let error as PwgKitError { throw error }
        catch let error as NSError { throw PwgKitError.CoreDataError(innerError: error)}
        catch { throw PwgKitError.otherError(innerError: error) }
    }

    /// Returns the IDs of the album and of all its sub-albums, i.e. the IDs of all the albums
    /// which the Piwigo server deletes when it deletes this album.
    /// The parent IDs stored in the upperIds attribute include the ID of the album itself,
    /// so a sub-album is an album whose upperIds contains the ID of the requested album.
    /// The ID of the requested album is always returned, even when it is not cached.
    public func getIDsOfAlbumAndSubAlbums(withID pwgID: Int32,
                                          inContext taskContext: NSManagedObjectContext) -> [Int32] {
        // Synchronous execution
        return taskContext.performAndWait { () -> [Int32] in
            // Create a fetch request for the Album entity
            let fetchRequest = Album.fetchRequest()
            fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Album.pwgID), ascending: true)]
            
            // Select albums:
            /// — from the current server which is accessible to the current user
            var andPredicates = [NSPredicate]()
            andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
            andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
            fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
            fetchRequest.returnsObjectsAsFaults = false
            fetchRequest.shouldRefreshRefetchedObjects = true
            
            // Select the album and its sub-albums
            let albums = (try? taskContext.fetch(fetchRequest)) ?? []
            var albumIDs = albums.filter({ album in
                album.pwgID == pwgID ||
                album.upperIds.components(separatedBy: ",").compactMap({ Int32($0) }).contains(pwgID)
            }).map(\.pwgID)
            
            // Return the ID of the requested album even if it is not in the cache
            if albumIDs.contains(pwgID) == false {
                albumIDs.insert(pwgID, at: 0)
            }
            return albumIDs
        }
    }


    // MARK: - Albums Missing Images
    /// Returns the IDs of the albums of the current user whose images are not all in cache
    /// (the criterion used by the album view to fetch images before presenting them).
    /// Images linked to an album when listing another album are counted: some images of an album
    /// may therefore be in cache although the album was never listed.
    /// The albums sharing a parent album with recently visited albums come first,
    /// then the others in the order of the album tree.
    public func getAlbumsMissingImages(inContext taskContext: NSManagedObjectContext) -> [(pwgID: Int32, nbImages: Int64)] {
        return taskContext.performAndWait { () -> [(pwgID: Int32, nbImages: Int64)] in
            let fetchRequest = Album.fetchRequest()
            var andPredicates = [NSPredicate]()
            andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
            andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
            andPredicates.append(NSPredicate(format: "pwgID > 0 AND nbImages > 0"))
            fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
            fetchRequest.relationshipKeyPathsForPrefetching = [#keyPath(Album.images)]
            let albums = (try? taskContext.fetch(fetchRequest)) ?? []

            // Parent albums of the recently visited albums
            let recentIDs = Set(CacheVars.shared.recentCategories.components(separatedBy: ",").compactMap({ Int32($0) }))
            let recentBranches = Set(albums.filter({ recentIDs.contains($0.pwgID) })
                .flatMap({ $0.upperIds.components(separatedBy: ",").compactMap({ Int32($0) }) }))

            return Self.albumsMissingImages(albums.map { album in
                (pwgID: album.pwgID, nbImages: album.nbImages, nbCachedImages: album.images?.count ?? 0,
                 upperIds: album.upperIds, globalRank: album.globalRank)
            }, recentBranches: recentBranches)
        }
    }

    /// Selects and sorts the albums missing images, see getAlbumsMissingImages(inContext:)
    static func albumsMissingImages(_ albums: [(pwgID: Int32, nbImages: Int64, nbCachedImages: Int, upperIds: String, globalRank: String)],
                                    recentBranches: Set<Int32>) -> [(pwgID: Int32, nbImages: Int64)] {
        return albums
            .filter({ Int64($0.nbCachedImages) < $0.nbImages })
            .map { album -> (album: (pwgID: Int32, nbImages: Int64), isRecent: Bool, rank: String) in
                let upperIds = Set(album.upperIds.components(separatedBy: ",").compactMap({ Int32($0) }))
                return ((album.pwgID, album.nbImages), upperIds.isDisjoint(with: recentBranches) == false, album.globalRank)
            }
            .sorted { lhs, rhs in
                if lhs.isRecent != rhs.isRecent { return lhs.isRecent }
                return lhs.rank.compare(rhs.rank, options: .numeric) == .orderedAscending
            }
            .map(\.album)
    }

    /// Groups albums so that the images of each group can be listed in pages of maxImages images:
    /// an album holding more than maxImages images forms a group of its own, listed over several pages,
    /// the other albums are grouped in their order as long as they hold no more than maxImages images
    /// in total, whatever the large albums placed between them.
    public static func batches(of albums: [(pwgID: Int32, nbImages: Int64)], maxImages: Int64) -> [[Int32]] {
        var batches = [[Int32]]()
        var batch = [Int32]()
        var count = Int64.zero
        for album in albums {
            // Large album ► group of its own
            if album.nbImages > maxImages {
                batches.append([album.pwgID])
                continue
            }

            // Small album ► added to the current group if it fits
            if batch.isEmpty == false, count + album.nbImages > maxImages {
                batches.append(batch)
                batch = []
                count = 0
            }
            batch.append(album.pwgID)
            count += album.nbImages
        }
        if batch.isEmpty == false {
            batches.append(batch)
        }
        return batches
    }


    // MARK: - Get Album of Other User
    /// Returns the requested album of the current user if it exists in the persistent store.
    public func getAlbum(withID pwgID: Int32, ofUserWithURI userURIstr: String,
                         inContext taskContext: NSManagedObjectContext) -> Album? {
        // Synchronous execution
        return taskContext.performAndWait { () -> Album? in
            guard let userData = try? UserProvider().getUser(withURIstr: userURIstr, inContext: taskContext),
                  let serverPath = userData.server?.path
            else { return nil }
            
            let fetchRequest = Self.fetchRequestOfAlbum(withID: pwgID, ofUser: userData.username, onServerAtPath: serverPath)
            return try? taskContext.fetch(fetchRequest).first
        }
    }
    
    public func getProperties(ofAlbumWithID pwgID: Int32, ofUserWithURI userURIstr: String,
                              inContext taskContext: NSManagedObjectContext) -> AlbumProperties? {
        // Synchronous execution
        return taskContext.performAndWait { () -> AlbumProperties? in
            return getAlbum(withID: pwgID, ofUserWithURI: userURIstr, inContext: taskContext)?.getProperties()
        }
    }
    
    
    // MARK: - Import Album Data
    /**
     Imports a JSON dictionary into the Core Data store on a private queue,
     processing the record in batches to avoid a high memory footprint.
     */
    private let batchSize = 256
    /// Returns the properties of the current user as stored at the end of the import:
    /// each batch updates the album IDs in which the user may upload images,
    /// so a snapshot taken before the import is stale (and must not be written back).
    @discardableResult
    public func importAlbums(_ albumArray: [CategoryGetInfo], recursively: Bool = false,
                             inParent parentId: Int32) async throws(PwgKitError) -> UserProperties {
        return try await importAlbums(albumArray, recursively: recursively, inParent: parentId, makeContext: nil)
    }
    
    /// - Parameter makeContext: Creates the contexts of another store, for the tests. The shared store is used when nil.
    func importAlbums(_ albumArray: [CategoryGetInfo], recursively: Bool, inParent parentId: Int32,
                      makeContext: (@Sendable () -> NSManagedObjectContext)?) async throws(PwgKitError) -> UserProperties {
        // We keep album UUIDs of albums to delete
        // Initialised and then updated at each iteration
        var albumToDeleteUUIDs: Set<String>? = nil

        // We shall perform at least one import in case where
        // the user did delete all albums
        guard albumArray.isEmpty == false else {
            let (_, userProperties) = try await importOneBatch([CategoryGetInfo](), recursively: recursively,
                                                               inParent: parentId, albumUUIDs: albumToDeleteUUIDs,
                                                               isLastBatch: true, makeContext: makeContext)
            return userProperties
        }
        
        // Process records in batches to avoid a high memory footprint.
        let count = albumArray.count
        
        // Determine the total number of batches.
        var numBatches = count / batchSize
        numBatches += count % batchSize > 0 ? 1 : 0
        
        // Loop over the batches
        var importedUserProperties: UserProperties? = nil
        for batchNumber in 0 ..< numBatches {
            
            // Determine the range for this batch.
            let batchStart = batchNumber * batchSize
            let batchEnd = batchStart + min(batchSize, count - batchNumber * batchSize)
            let range = batchStart..<batchEnd
            
            // Create a batch for this range from the decoded JSON.
            let albumsBatch = Array(albumArray[range])
            
            // Stop the entire import if any batch is unsuccessful.
            let (albumUUIDs, userProperties) = try await importOneBatch(albumsBatch, recursively: recursively,
                                                                        inParent: parentId, albumUUIDs: albumToDeleteUUIDs,
                                                                        isLastBatch: batchNumber == numBatches - 1,
                                                                        makeContext: makeContext)
            albumToDeleteUUIDs = albumUUIDs
            importedUserProperties = userProperties
        }
        
        // The last batch holds the rights of every album imported above
        guard let importedUserProperties
        else { throw PwgKitError.userNotFound }
        return importedUserProperties
    }
    
    /**
     Imports one batch of albums, creating managed objects from the new data,
     and saving them to the persistent store, on a private queue. After saving,
     resets the context to clean up the cache and lower the memory footprint.
     
     This function catches throws within the closure and uses a return value
     to indicate whether the import is successful.
     */
    private func importOneBatch(_ albumsBatch: [CategoryGetInfo], recursively: Bool = false,
                                inParent parentId: Int32, albumUUIDs: Set<String>?, isLastBatch: Bool,
                                makeContext: (@Sendable () -> NSManagedObjectContext)?) async throws(PwgKitError) -> (Set<String>, UserProperties) {
        // Get background context
        /// This context is dropped when the import returns: it has no reason to merge the saves
        /// of the other imports running at the same time.
        let usesSharedStore = makeContext == nil
        let bckgContext = makeContext?() ?? DataController.shared.newTaskContext(autoMergingChanges: false)
        
        // The asynchronous variant of perform() suspends this task instead of
        // blocking the thread it runs on. performAndWait() would park a thread of
        // the cooperative pool for the whole import, starving the other tasks and
        // actors (e.g. the ImageDownloader would not serve any thumbnail).
        /// The UUIDs of albums to delete and the user's properties are returned by the closure
        /// rather than collected in variables captured by it, which it could not mutate safely.
        do {
            return try await bckgContext.perform { () throws -> (Set<String>, UserProperties) in
                // For remembering which albums to delete
                var albumToDeleteUUIDs = Set<String>()

                // Retrieve albums in persistent store
                let fetchRequest = Album.fetchRequest()
                fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Album.globalRank), ascending: true)]
                
                // Retrieve albums:
                /// — from the current server
                /// — whose ID is the ID of the parent album because pwg.categories.getList also returns the parent album
                /// — whose parent ID is the ID of the parent album
                /// — whose ID is positive i.e. not a smart album
                var andPredicates = [NSPredicate]()
                andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
                andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
                if recursively {
                    andPredicates.append(NSPredicate(format: "pwgID >= 0"))
                } else {
                    var orSubpredicates = [NSPredicate]()
                    orSubpredicates.append(NSPredicate(format: "pwgID == %i", parentId))
                    orSubpredicates.append(NSPredicate(format: "parentId == %i", parentId))
                    andPredicates.append(NSCompoundPredicate(orPredicateWithSubpredicates: orSubpredicates))
                }
                fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
                fetchRequest.returnsObjectsAsFaults = false
                fetchRequest.shouldRefreshRefetchedObjects = true
                
                // Perform the fetch.
                let cachedAlbums:[Album] = try bckgContext.fetch(fetchRequest)
                
                // Initialise set of album UUIDs during the first iteration
                if albumUUIDs == nil {
                    // Store UUIDs of present list of albums, except root which must not be deleted
                    albumToDeleteUUIDs = Set(cachedAlbums.filter({$0.pwgID != 0}).map({$0.uuid}))
                } else {
                    // Resume UUIDs of albums to delete
                    albumToDeleteUUIDs = albumUUIDs ?? Set<String>()
                }
                
                // Get current user object (should exist at this stage)
                let user = try UserProvider().getCurrentUser(inContext: bckgContext)
                let userURIstr = user.objectID.uriRepresentation().absoluteString

                // Loop over fetched albums
                for albumData in albumsBatch {
                    
                    // Index of this new album in cache
                    guard let ID = albumData.id else { continue }
                    if let index = cachedAlbums.firstIndex(where: { $0.pwgID == ID }) {
                        // Update the album's properties using the raw data
                        // The current user will be added so that we know which albums
                        // are accessible to that user.
                        try cachedAlbums[index].update(with: albumData, userURIstr: userURIstr)
                        
                        // IDs of albums to which the user has upload access
                        // are stored in the uploadRights attribute.
                        if albumData.hasUploadRights {
                            user.addUploadRightsToAlbum(withID: ID)
                        } else {
                            user.removeUploadRightsToAlbum(withID: ID)
                        }
                        
                        // Do not delete this album during the last iteration of the import
                        albumToDeleteUUIDs.remove(cachedAlbums[index].uuid)
                        
                        // Remember when this album was fetched
                        cachedAlbums[index].dateGetImages = Date.timeIntervalSinceReferenceDate
                    }
                    else {
                        // Create an Album managed object on the private queue context.
                        let album = Album(context: bckgContext)
                        
                        do {
                            // Populate the Album's properties using the raw data.
                            try album.update(with: albumData, userURIstr: userURIstr)

                            // IDs of albums to which the user has upload access
                            // are stored in the uploadRights attribute.
                            if albumData.hasUploadRights {
                                user.addUploadRightsToAlbum(withID: ID)
                            } else {
                                user.removeUploadRightsToAlbum(withID: ID)
                            }
                            
                            // Remember when this album was fetched
                            album.dateGetImages = Date.timeIntervalSinceReferenceDate
                        }
                        catch {
                            // Delete invalid Album from the private queue context.
                            bckgContext.delete(album)
                            throw error
                        }
                    }
                }

                // Remember when the parent album was fetched when the server did not return it,
                // i.e. the root album which does not exist on the server and is created locally.
                // Without this, its dateGetImages would keep its default value and the album
                // would be fetched again at each appearance.
                if albumsBatch.contains(where: { $0.id == parentId }) == false,
                   let index = cachedAlbums.firstIndex(where: { $0.pwgID == parentId }) {
                    cachedAlbums[index].dateGetImages = Date.timeIntervalSinceReferenceDate
                }

                // The ranks of deeper sub-albums are not returned by a non-recursive fetch
                // and depend on those of the albums imported above
                if recursively == false {
                    let subAlbumIDs = albumsBatch.filter({ $0.id != parentId && ($0.nbCategories ?? 0) > 0 }).compactMap(\.id)
                    try AlbumProvider.updateRanks(ofAlbumsInside: subAlbumIDs, inContext: bckgContext)
                }

                // Delete albums if this is the last iteration
                /// The last batch may be full, i.e. its size does not tell whether it is the last one.
                if isLastBatch,
                   albumToDeleteUUIDs.isEmpty == false {
                    // Select albums not returned by the fetch, i.e. albums deleted on the server
                    let albumsToDelete = cachedAlbums.filter({albumToDeleteUUIDs.contains($0.uuid)})
                    let deletedAlbumIDs = albumsToDelete.map({ $0.pwgID })
                    
                    // Check whether the auto-upload destination album, or one of its parent albums,
                    // was deleted on the server
                    if AlbumProvider.wasAutoUploadDestinationDeleted(amongAlbumsWithIDs: deletedAlbumIDs,
                                                                     inContext: bckgContext) {
                        NotificationCenter.default.post(name: .pwgDisableAutoUpload, object: nil)
                    }
                    
                    // Inform that these albums were deleted on the server so that, for instance,
                    // the upload requests targeting them are deleted too (see UploadManager)
                    if deletedAlbumIDs.isEmpty == false {
                        NotificationCenter.default.post(name: .pwgAlbumsDeletedOnServer, object: nil,
                                                        userInfo: ["albumIds" : deletedAlbumIDs])
                    }
                    
                    // Delete from the cache albums deleted on the server
                    albumsToDelete.forEach { album in
                        #if DEBUG
                        debugPrint("••> delete album with ID:\(album.pwgID), name:\(album.name), UUID:\(album.uuid)")
                        #endif
                        bckgContext.delete(album)
                    }
                }
                
                // Save all insertions from the context to the store.
                bckgContext.saveIfNeeded()

                // The import is the only writer of the album IDs in which the user may upload.
                // Its properties are collected once saved, so that views adopt them instead of
                // a snapshot taken before this import, and before reset() turns the User instance into a fault.
                let importedUserProperties = user.getProperties()

                // Reset the taskContext to free the cache and lower the memory footprint.
                bckgContext.reset()
                
                // Save cached data in the main thread
                if usesSharedStore {
                    Task { @MainActor in
                        DataController.shared.mainContext.saveIfNeeded()
                    }
                }

                return (albumToDeleteUUIDs, importedUserProperties)
            }
        }
        catch let error as PwgKitError { throw error }
        catch let error as NSError { throw PwgKitError.CoreDataError(innerError: error)}
        catch let error { throw PwgKitError.otherError(innerError: error) }
    }
    
    /// Aligns the global ranks of the cached albums contained in the given albums, at all levels.
    /// The global rank of an album starts with the one of its parent, e.g. "5.1" in album "5". When albums
    /// are added, deleted or moved on the server, the rank of the parent may become "2" although only
    /// a recursive fetch returns the new ranks of its sub-albums. Their position inside the parent album,
    /// i.e. the last number, is kept because it is only known by fetching the content of that album.
    /// Without this, lists sorted by global rank present the sub-albums below another album.
    /// This method is static so that the import closure does not capture self,
    /// and must be called on the queue of the provided context.
    static func updateRanks(ofAlbumsInside albumIDs: [Int32],
                            inContext taskContext: NSManagedObjectContext) throws {
        if albumIDs.isEmpty { return }

        // Retrieve the albums of the current user, except the smart albums
        let fetchRequest = Album.fetchRequest()
        var andPredicates = [NSPredicate]()
        andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
        andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
        andPredicates.append(NSPredicate(format: "pwgID > 0"))
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
        fetchRequest.returnsObjectsAsFaults = false
        let albums = try taskContext.fetch(fetchRequest)
        let subAlbums = Dictionary(grouping: albums, by: { $0.parentId })

        // Go down the album tree
        var parentIDs = Set(albumIDs)
        var parents = albums.filter({ parentIDs.contains($0.pwgID) })
        while let parent = parents.popLast() {
            if parent.globalRank.isEmpty { continue }
            for album in subAlbums[parent.pwgID] ?? [] {
                if let position = album.globalRank.split(separator: ".").last {
                    let newGlobalRank = parent.globalRank + "." + position
                    if album.globalRank != newGlobalRank {
                        album.globalRank = newGlobalRank
                    }
                }
                // Each album is visited once, even if the cached tree is inconsistent
                if parentIDs.insert(album.pwgID).inserted {
                    parents.append(album)
                }
            }
        }
    }

    /// Returns whether the auto-upload destination album is one of the albums deleted on the
    /// server, or a sub-album of one of them, i.e. whether auto-uploading should be disabled.
    /// A non-recursive import only considers the albums of the parent album it fetched, so the
    /// destination album may still be in cache while one of its parent albums was deleted.
    /// This method is static so that the import closure does not capture self,
    /// and must be called on the queue of the provided context.
    fileprivate static func wasAutoUploadDestinationDeleted(amongAlbumsWithIDs albumIDs: [Int32],
                                                            inContext taskContext: NSManagedObjectContext) -> Bool {
        // Was the destination album itself deleted?
        let autoUploadID = UploadVars.shared.autoUploadCategoryId
        if albumIDs.contains(autoUploadID) { return true }
        
        // Is a destination album still expected? (the root album cannot be deleted)
        if autoUploadID <= Int32.zero { return false }
        
        // Retrieve the destination album of the current user
        guard let album = try? taskContext.fetch(fetchRequestOfAlbum(withID: autoUploadID)).first
        else { return false }
        
        // Was one of its parent albums deleted?
        return album.upperIds.components(separatedBy: ",").compactMap({ Int32($0) })
            .contains(where: { albumIDs.contains($0) })
    }
    
    
    // MARK: - Import Shared Album Data
    /**
     Stores in the albums of the current user the share data returned by sharealbum.getList.
     
     The ShareAlbum plugin returns every share of the server: shares of albums which are not
     accessible to this user are not in the cache and are simply ignored. Conversely, albums
     which are not in the list are not shared anymore — a share can be cancelled or created
     from the web UI at any time — so their share data is cleared.
     
     Only the albums of the current user are considered: the plugin does not scope its list,
     but the app only ever presents and shares the albums this user can access.
     */
    public func importShares(_ shares: [ShareAlbumGetInfo]) async throws(PwgKitError) {
        // Get background context
        let bckgContext = DataController.shared.newTaskContext()
        
        // Do {} below is used to allow typed throws
        do {
            try await bckgContext.perform { () throws -> Void in
                // Create a fetch request for the Album entity
                let fetchRequest = Album.fetchRequest()
                fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Album.pwgID), ascending: true)]
                
                // Retrieve albums:
                /// — from the current server which are accessible to the current user
                /// — whose ID is positive, i.e. which are not smart albums
                var andPredicates = [NSPredicate]()
                andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
                andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
                andPredicates.append(NSPredicate(format: "pwgID > 0"))
                fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
                fetchRequest.returnsObjectsAsFaults = false
                fetchRequest.shouldRefreshRefetchedObjects = true
                
                // Perform the fetch.
                let cachedAlbums: [Album] = try bckgContext.fetch(fetchRequest)
                
                // Loop over the cached albums so that the albums which are not shared
                // anymore see their share data cleared.
                for album in cachedAlbums {
                    if let shareData = shares.first(where: { $0.catID?.int32Value == album.pwgID }) {
                        album.update(with: shareData)
                    } else {
                        album.removeShareData()
                    }
                }
                
                // Save all changes from the context to the store.
                bckgContext.saveIfNeeded()
                
                // Reset the taskContext to free the cache and lower the memory footprint.
                bckgContext.reset()
                
                // Save cached data in the main thread
                Task { @MainActor in
                    DataController.shared.mainContext.saveIfNeeded()
                }
            }
        }
        catch let error as PwgKitError { throw error }
        catch let error as NSError { throw PwgKitError.CoreDataError(innerError: error)}
        catch let error { throw PwgKitError.otherError(innerError: error) }
    }
    
    
    /**
     Stores the share data of a single album, after creating, renewing or cancelling its share.
     A nil shareData clears the share data, i.e. marks the album as not shared.
     */
    public func updateShare(_ shareData: ShareAlbumGetInfo?, ofAlbumWithID pwgID: Int32,
                            inContext taskContext: NSManagedObjectContext) throws(PwgKitError) {
        // Do {} below is used to allow typed throws
        do {
            // Synchronous execution
            try taskContext.performAndWait {
                // Retrieve Album instance
                guard let album = getAlbum(withID: pwgID, inContext: taskContext)
                else { throw PwgKitError.albumNotFound }
                
                // Update or clear the share data
                if let shareData {
                    album.update(with: shareData)
                } else {
                    album.removeShareData()
                }
                taskContext.saveIfNeeded()
            }
        }
        catch let error as PwgKitError { throw error }
        catch let error as NSError { throw PwgKitError.CoreDataError(innerError: error)}
        catch let error { throw PwgKitError.otherError(innerError: error) }
    }
    
    
    // MARK: - Update Albums
    public func updateAlbum(withProperties properties: AlbumProperties,
                            inContext taskContext: NSManagedObjectContext) throws(PwgKitError) {
        // Do {} below is used to allow typed throws
        do {
            // Synchronous execution
            return try taskContext.performAndWait {
                // Retrieve Album instance
                guard let albumURI = URL(string: properties.URIstr),
                      let albumID = taskContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: albumURI),
                      let album = try taskContext.existingObject(with: albumID) as? Album
                else { throw PwgKitError.albumNotFound }
                                
                // Update properties
                try album.update(with: properties)
                taskContext.saveIfNeeded()
            }
        }
        catch let error as PwgKitError { throw error }
        catch let error as NSError { throw PwgKitError.CoreDataError(innerError: error)}
        catch let error { throw PwgKitError.otherError(innerError: error) }
    }
    
    
    // MARK: - Images Related Utilities
    /**
     Add/substract the number of moved images to
     - the attribute 'nbImages' of the album.
     - the attribute 'totalNbImages' of the album and its parent albums.
     N.B.: Parent albums are updated in the background.
     */
    public func updateAlbums(addingImages nbImages: Int64, toAlbumWithID pwgID: Int32,
                             belongingToUser userURIstr: String,
                             inContext taskContext: NSManagedObjectContext) throws(PwgKitError) {
        // Do {} below is used to allow typed throws
        do {
            // Synchronous execution
            try taskContext.performAndWait { () -> Void in
                // Retrieve album instance
                guard let album = getAlbum(withID: pwgID, ofUserWithURI: userURIstr, inContext: taskContext)
                else { throw PwgKitError.albumNotFound }
                
                // Update album instance
                try self.updateAlbums(addingImages: nbImages, toAlbum: album, inContext: taskContext)
            }
        }
        catch let error as PwgKitError { throw error }
        catch { throw PwgKitError.otherError(innerError: error) }
    }
    
    /**
     Adopt the number of images which the server counts in an album, and report the difference to
     - the attribute 'totalNbImages' of the album and its parent albums.
     N.B.: Parent albums are updated in the background.
     
     Preferred to updateAlbums(addingImages:) whenever the server provides its own count, e.g. when
     the lounge is emptied after a series of uploads: a count adopted as a whole cannot drift, while
     increments applied from several background contexts at once overwrite one another.
     */
    public func updateAlbums(withNberOfImages nbImages: Int64, ofAlbumWithID pwgID: Int32,
                             belongingToUser userURIstr: String,
                             inContext taskContext: NSManagedObjectContext) throws(PwgKitError) {
        // Do {} below is used to allow typed throws
        do {
            // Synchronous execution
            try taskContext.performAndWait { () -> Void in
                // Retrieve album instance
                guard let album = getAlbum(withID: pwgID, ofUserWithURI: userURIstr, inContext: taskContext)
                else { throw PwgKitError.albumNotFound }
                
                // Nothing to do when the album already holds that number of images
                let difference = nbImages - album.nbImages
                if difference == .zero { return }
                
                // Adopt the number of images counted by the server
                album.nbImages = nbImages
                
                // Report the difference to the total, which also counts the sub-albums
                let (total, overflow) = album.totalNbImages.addingReportingOverflow(difference)
                if overflow == false {      // Avoids possible crash with e.g. smart albums
                    album.totalNbImages = total
                }
                
                // Keep 'date_last' set as expected by the server
                if difference > .zero {
                    album.dateLast = max(Date.timeIntervalSinceReferenceDate, album.dateLast)
                }
                
                // Update parent albums in the background
                try self.updateParents(ofAlbum: album, nbImages: difference, inContext: taskContext)
            }
        }
        catch let error as PwgKitError { throw error }
        catch { throw PwgKitError.otherError(innerError: error) }
    }
    
    public func updateAlbums(addingImages nbImages: Int64, toAlbum album: Album,
                             inContext taskContext: NSManagedObjectContext) throws {
        // Add images from album
        album.nbImages += nbImages
        if album.totalNbImages < (Int64.max - nbImages) {   // Avoids possible crash with e.g. smart albums
            album.totalNbImages += nbImages
        }
        
        // Keep 'date_last' set as expected by the server
        album.dateLast = max(Date.timeIntervalSinceReferenceDate, album.dateLast)
        
        // Update parent albums in the background
        try self.updateParents(ofAlbum: album, nbImages: +(nbImages), inContext: taskContext)
    }
    
    public func updateAlbums(removingImages nbImages: Int64, fromAlbum album: Album,
                             inContext taskContext: NSManagedObjectContext) throws {
        // Removes image from album
        album.nbImages -= nbImages
        if album.totalNbImages > (Int64.min + nbImages) {   // Avoids possible crash with e.g. smart albums
            album.totalNbImages -= nbImages
        }
        
        // Keep 'date_last' set as expected by the server
        var dateLast = DateUtilities.unknownDateInterval    // i.e. unknown date
        for keptImage in album.images ?? Set<Image>() {
            if dateLast < keptImage.datePosted {
                dateLast = keptImage.datePosted
            }
        }
        album.dateLast = dateLast
        
        // Reset source album thumbnail if necessary
        if album.nbImages == 0 {
            album.thumbnailId = Int64.zero
            album.thumbnailUrl = nil
        }
        
        // Update parent albums in the background
        try self.updateParents(ofAlbum: album, nbImages: -(nbImages), inContext: taskContext)
    }
    
    private func updateParents(ofAlbum album: Album, nbImages: Int64,
                               inContext taskContext: NSManagedObjectContext) throws {
        // Retrieve parent albums
        let fetchRequest = Album.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Album.globalRank), ascending: true,
                                                         selector: #selector(NSString.localizedStandardCompare(_:)))]
        // Retrieve all parent albums:
        /// — from the current server
        /// — whose ID is the ID of a parent album
        /// — whose ID is not the one of the root album
        var andPredicates = [NSPredicate]()
        andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
        andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
        let parentIDs = album.upperIds.components(separatedBy: ",").compactMap({Int32($0)})
            .filter({ [0, album.pwgID].contains($0) == false })
        andPredicates.append(NSPredicate(format: "pwgID IN %@", parentIDs))
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
        fetchRequest.returnsObjectsAsFaults = false
        fetchRequest.shouldRefreshRefetchedObjects = true
        
        // Update parent albums
        let parentAlbums = try taskContext.fetch(fetchRequest)
        parentAlbums.forEach { parentAlbum in
            // Update number of images
            parentAlbum.totalNbImages += nbImages
        }
    }
    
    
    // MARK: - Clear Album Data
    /**
     Return number of albums stored in cache
     */
    /// Number of albums of the current user, or of all the users of the current server
    /// (the cache of a server is shown and cleared for all its accounts in Settings)
    public func getObjectCount(ofAllAccounts: Bool = false, inContext taskContext: NSManagedObjectContext) -> Int64 {
        
        // Create a fetch request for the Album entity
        let fetchRequest = NSFetchRequest<NSNumber>(entityName: "Album")
        fetchRequest.resultType = .countResultType
        
        // Select albums of the current server, and of the current user unless all accounts are counted
        var andPredicates = [NSPredicate]()
        andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
        if ofAllAccounts == false {
            andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
        }
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
        
        // Fetch number of objects
        do {
            let countResult = try taskContext.fetch(fetchRequest)
            return countResult.first!.int64Value
        }
        catch let error {
            #if DEBUG
            debugPrint("••> Album count not fetched \(error)")
            #endif
        }
        return Int64.zero
    }
    
    /**
     Clear cached Core Data album entry
     */
    /// Deletes the albums of the current user, or of all the users of the current server
    public func clearAll(ofAllAccounts: Bool = false) {
        
        // Create a fetch request for the Album entity
        let fetchRequest = Album.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Album.globalRank), ascending: true)]
        
        // Select albums of the current server, and of the current user unless all accounts are cleared
        var andPredicates = [NSPredicate]()
        andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
        if ofAllAccounts == false {
            andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
        }
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
        fetchRequest.returnsObjectsAsFaults = true
        fetchRequest.shouldRefreshRefetchedObjects = true

        // Create batch delete request
        let batchDeleteRequest = NSBatchDeleteRequest(fetchRequest: fetchRequest as! NSFetchRequest<any NSFetchRequestResult>)
        
        // Execute batch delete request
        let bckgContext = DataController.shared.newTaskContext()
        try? bckgContext.executeAndMergeChanges(using: batchDeleteRequest)
    }
}
