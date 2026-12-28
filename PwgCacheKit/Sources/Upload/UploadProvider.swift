//
//  UploadProvider.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 22/03/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//

import CoreData
import Photos
import PwgKit

public final class UploadProvider: Sendable {
    
    public init() {}    // To make this class public
    
    // MARK: - Sort Descriptors & Predicates
    /// Computed rather than lazy: a lazy var is mutable state, which a Sendable class cannot hold,
    /// and NSPredicate/NSSortDescriptor are not Sendable, which rules out static constants.
    private var sortDescriptors: [NSSortDescriptor] {
        // Priority to uploads requested manually, oldest ones first
        var sortDescriptors = [NSSortDescriptor(key: #keyPath(Upload.markedForAutoUpload), ascending: true)]
        sortDescriptors.append(NSSortDescriptor(key: #keyPath(Upload.requestDate), ascending: true))
        // Both halves of a Live Photo are requested at the very same date:
        // the photo (.original) is uploaded before its video (.pairedVideo).
        sortDescriptors.append(NSSortDescriptor(key: #keyPath(Upload.assetPart), ascending: true))
        return sortDescriptors
    }
    
    private var accountPredicates: [NSPredicate] {
        var andPredicates = [NSPredicate]()
        andPredicates.append(NSPredicate(format: "user.server.path == $serverPath"))
        andPredicates.append(NSPredicate(format: "user.username == $userName"))
        return andPredicates
    }
        
    private var pendingPredicate: NSPredicate {
        // Retrieves only non-completed upload requests
        var andPredicates = accountPredicates
        let unwantedStates: [pwgUploadState] = [.finished, .moderated]
        andPredicates.append(NSPredicate(format: "NOT (requestState IN %@)", unwantedStates.map({$0.rawValue})))
        return NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
    }
    
    var completedPredicate: NSPredicate {
        var andPredicates = accountPredicates
        let states: [pwgUploadState] = [.finished, .moderated]
        andPredicates.append(NSPredicate(format: "requestState IN %@", states.map({$0.rawValue})))
        return NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
    }

    
    // MARK: - Add/Update Upload Requests
    /**
     Adds or updates a batch of upload requests into the Core Data store on the PwgUploadKit private queue,
     processing the record in batches to avoid a high memory footprint.
     */
    public func importUploads(from uploadRequest: [UploadProperties],
                              inContext taskContext: NSManagedObjectContext) async throws -> [NSManagedObjectID] {
        // Return immediately if empty
        guard uploadRequest.isEmpty == false
        else { return [] }
        
        // Process records in batches to avoid a high memory footprint.
        let batchSize = 256
        let count = uploadRequest.count
        
        // Determine the total number of batches.
        var numBatches = count / batchSize
        numBatches += count % batchSize > 0 ? 1 : 0
        
        // Loop over the batches
        var uploadIDs: [NSManagedObjectID] = []
        for batchNumber in 0 ..< numBatches {
            
            // Determine the range for this batch.
            let batchStart = batchNumber * batchSize
            let batchEnd = batchStart + min(batchSize, count - batchNumber * batchSize)
            let range = batchStart..<batchEnd
            
            // Create a batch for this range from the decoded JSON.
            let uploadsBatch = Array(uploadRequest[range])
            
            // Stop the import if this batch is unsuccessful.
            let uploadIDsInBatch = try await importOneBatch(uploadsBatch, inContext: taskContext)
            uploadIDs.append(contentsOf: uploadIDsInBatch)
        }
        return uploadIDs
    }
    
    /**
     Adds or updates one batch of upload requests, creating managed objects from the new data,
     and saving them to the persistent store, on the PwgUploadKit private queue. After saving,
     resets the context to clean up the cache and lower the memory footprint.
     */
    private func importOneBatch(_ uploadsBatch: [UploadProperties],
                                inContext taskContext: NSManagedObjectContext) async throws -> [NSManagedObjectID]
    {
        // Do {} below is used to allow typed throws
        do {
            // Synchronous execution in the PwgUploadKit background thread
            return try taskContext.performAndWait { () -> [NSManagedObjectID] in
                // Runs on the URLSession's delegate queue so it won’t block the main thread.
                // Main context automatically sees changes via merge
                var uploadIDs: [NSManagedObjectID] = []
                
                // Get current user account (should exist at this stage)
                let user = try UserProvider().getCurrentUser(inContext: taskContext)
                
                // Retrieve existing uploads
                // Create a fetch request for the Upload entity sorted by localIdentifier
                let fetchRequest = Upload.fetchRequest()
                fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Upload.localIdentifier), ascending: true)]
                
                // Select upload requests:
                /// — for the current server and user only
                var andPredicates = [NSPredicate]()
                andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
                andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
                fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
                fetchRequest.returnsObjectsAsFaults = false
                fetchRequest.shouldRefreshRefetchedObjects = true
                
                // Loop over new uploads
                let cachedUploads = try taskContext.fetch(fetchRequest)
                for uploadData in uploadsBatch {
                    // Index of this new upload in cache
                    /// Both halves of a Live Photo share the same identifier and are told apart
                    /// by the part of the asset they carry.
                    if let index = cachedUploads.firstIndex( where: { $0.localIdentifier == uploadData.localIdentifier
                                                                      && $0.part == uploadData.assetPart }) {
                        // Get tag instances
                        let tags = try TagProvider().getTags(withIDs: uploadData.tagIds, taskContext: taskContext)
                        
                        // Update the update's properties using the raw data
                        try cachedUploads[index].update(with: uploadData, tags: tags, forUser: user)
                                                
                        // Append updated upload request ID
                        uploadIDs.append(cachedUploads[index].objectID)
                    }
                    else {
                        // Create an Upload managed object on the private queue context.
                        guard let upload = NSEntityDescription.insertNewObject(forEntityName: "Upload", into: taskContext) as? Upload
                        else { throw PwgKitError.uploadCreationError }
                        
                        do {
                            // Populate the Upload's properties using the data.
                            let tags = try TagProvider().getTags(withIDs: uploadData.tagIds, taskContext: taskContext)
                            try upload.update(with: uploadData, tags: tags, forUser: user)
                                                        
                            // Append new upload request ID
                            try taskContext.obtainPermanentIDs(for: [upload])
                            uploadIDs.append(upload.objectID)
                        }
                        catch {
                            // Delete invalid Upload from the private queue context.
                            taskContext.delete(upload)
                            
                            // Save all insertions from the context to the store.
                            taskContext.saveIfNeeded()
                            
                            // Reset the taskContext to free the cache and lower the memory footprint.
                            taskContext.reset()

                            throw error
                        }
                    }
                }
                
                // Save all insertions from the context to the store.
                taskContext.saveIfNeeded()
                
                // Reset the taskContext to free the cache and lower the memory footprint.
                taskContext.reset()

                // Return new and updated upload request IDs
                return uploadIDs
            }
        }
        catch let error as PwgKitError { throw error }
        catch let error as NSError { throw PwgKitError.CoreDataError(innerError: error) }
        catch { throw PwgKitError.otherError(innerError: error) }
    }
    
    /**
     Clear status of Core Data upload requests on the PwgUploadKit private queue
     */
    public func clearFailedUploads(_ toResume: [NSManagedObjectID],
                                   inContext taskContext: NSManagedObjectContext)
    -> (toPrepare: [NSManagedObjectID], toTransfer: [NSManagedObjectID])
    {
        /// The elements are labelled because both are arrays of upload IDs: an unlabelled
        /// tuple is easily bound in the wrong order by a caller, which would send a request
        /// waiting for a transfer to the preparation queue and vice versa.
        taskContext.performAndWait { () -> (toPrepare: [NSManagedObjectID], toTransfer: [NSManagedObjectID]) in
            // Upload requests to resume
            var toPrepare: [NSManagedObjectID] = []
            var toTransfer: [NSManagedObjectID] = []
            
            // Loop over the failed uploads
            for uploadID in toResume {
                // Retrieve upload object
                guard let failedUpload = try? taskContext.existingObject(with: uploadID) as? Upload
                else { continue }
                
                // Change state
                switch failedUpload.state {
                case .uploading, .uploadingError:
                    // -> Will retry to transfer the image
                    failedUpload.requestState = pwgUploadState.prepared.rawValue
                    failedUpload.requestSectionKey = pwgUploadState.prepared.sectionKey
                    failedUpload.requestError = ""
                    toTransfer.append(uploadID)

                case .finishing, .finishingError:
                    // -> Will retry to finish the upload
                    failedUpload.requestState = pwgUploadState.uploaded.rawValue
                    failedUpload.requestSectionKey = pwgUploadState.uploaded.sectionKey
                    failedUpload.requestError = ""
                    toTransfer.append(uploadID)
                    
                default:
                    // —> Will retry from scratch
                    failedUpload.requestState = pwgUploadState.waiting.rawValue
                    failedUpload.requestSectionKey = pwgUploadState.waiting.sectionKey
                    failedUpload.requestError = ""
                    toPrepare.append(uploadID)
                }
            }
            
            // Save modifications from the context to the store
            taskContext.saveIfNeeded()
            
            // Reset the taskContext to free the cache and lower the memory footprint.
            taskContext.reset()
            
            // Return IDs of upload requests to resume
            return (toPrepare, toTransfer)
        }
    }
    
    /**
     Updates an Upload instance from updated properties
     */
    public func updateUpload(withID uploadID: NSManagedObjectID, properties uploadData: UploadProperties,
                             inContext taskContext: NSManagedObjectContext) throws -> Void {
        try taskContext.performAndWait {
            // Get current user account
            guard let userURI = URL(string: uploadData.userURIstr),
                  let userID = taskContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: userURI),
                  let user = try taskContext.existingObject(with: userID) as? User
            else { throw PwgKitError.userCreationError }
            if user.isFault {
                // user is not fired yet.
                user.willAccessValue(forKey: nil)
                user.didAccessValue(forKey: nil)
            }
            
            // Retrieve upload object
            guard let upload = try taskContext.existingObject(with: uploadID) as? Upload
            else { throw PwgKitError.missingUploadData }
            
            // Get tag instances
            let tags = try TagProvider().getTags(withIDs: uploadData.tagIds, taskContext: taskContext)
            
            // Update the update's properties using the raw data
            try upload.update(with: uploadData, tags: tags, forUser: user)
            
            // Save modifications from the context’s parent store
            taskContext.saveIfNeeded()
        }
    }
    
    
    // MARK: - Get Upload Data
    /**
     Return the number of upload requests stored in cache
     */
    public func getTotalCount(inContext taskContext: NSManagedObjectContext) -> Int64
    {
        taskContext.performAndWait { () -> Int64 in
            // Create a fetch request for the Upload entity
            let fetchRequest = NSFetchRequest<NSNumber>(entityName: "Upload")
            fetchRequest.resultType = .countResultType
            
            // Select upload requests:
            /// — for the current server and user only
            var andPredicates = [NSPredicate]()
            andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
            andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
            fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
            
            // Fetch number of objects
            do {
                let countResult = try taskContext.fetch(fetchRequest)
                return countResult.first!.int64Value
            }
            catch let error {
                #if DEBUG
                debugPrint("••> Upload count not fetched: \(error.localizedDescription)")
                #endif
            }
            return Int64.zero
        }
    }
    
    /**
     Return the beginnings of the names of the files stored in the Uploads directory for the upload requests
     of the current account, or of all accounts: the name of a file starts with the file key of its request,
     slashes replaced by dashes (see UploadManager.getUploadFileURL()).
     */
    public func getFilePrefixes(ofAllAccounts: Bool = false, inContext taskContext: NSManagedObjectContext) -> [String]
    {
        taskContext.performAndWait { () -> [String] in
            // Create a fetch request for the Upload entity
            let fetchRequest = Upload.fetchRequest()

            // Select upload requests of the current server and user, unless all accounts are selected
            if ofAllAccounts == false {
                var andPredicates = [NSPredicate]()
                andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
                andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
                fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
            }

            // Fetch upload requests
            do {
                let uploads = try taskContext.fetch(fetchRequest)
                return uploads.map { upload in
                    let prefix = upload.fileKey.replacingOccurrences(of: "/", with: "-")
                    return prefix.isEmpty ? "file-" + String(Int64(upload.creationDate)) : prefix
                }
            }
            catch let error {
                #if DEBUG
                debugPrint("••> Upload requests not fetched: \(error.localizedDescription)")
                #endif
            }
            return []
        }
    }

    /**
        Retrieve the number of pending upload requests
     */
    public func getCountOfPendingUploads(inContext taskContext: NSManagedObjectContext) -> Int
    {
         taskContext.performAndWait { () -> Int in
            
            // Create a fetch request for the Upload entity sorted by date (oldest first)
            let fetchRequest = NSFetchRequest<NSNumber>(entityName: "Upload")
            fetchRequest.resultType = .countResultType

            // Retrieves only non-completed upload requests
            let variables = ["serverPath" : ServerVars.shared.serverPath,
                             "userName"   : ServerVars.shared.username]
            fetchRequest.predicate = pendingPredicate.withSubstitutionVariables(variables)
            fetchRequest.shouldRefreshRefetchedObjects = true

            // Fetch number of objects
            do {
                let countResult = try taskContext.fetch(fetchRequest)
                return countResult.first!.intValue
            }
            catch let error {
                #if DEBUG
                debugPrint("••> Upload count not fetched: \(error.localizedDescription)")
                #endif
            }
            return Int.zero
        }
    }
    
    /**
        Retrieve the states of all pending upload requests, i.e. including those which failed.
        Only the state is fetched so that this method can be called repeatedly to follow the uploads.
     */
    public func getStatesOfPendingUploads(inContext taskContext: NSManagedObjectContext) -> [NSManagedObjectID : pwgUploadState]
    {
        taskContext.performAndWait { () -> [NSManagedObjectID : pwgUploadState] in
            
            // Will return the ID and the state of the upload requests
            let objectID = NSExpressionDescription()
            objectID.name = "objectID"
            objectID.expression = NSExpression.expressionForEvaluatedObject()
            objectID.expressionResultType = .objectIDAttributeType
            let fetchRequest = NSFetchRequest<NSDictionary>(entityName: "Upload")
            fetchRequest.resultType = .dictionaryResultType
            fetchRequest.propertiesToFetch = [objectID, "requestState"]
            
            // Retrieves only non-completed upload requests
            let variables = ["serverPath" : ServerVars.shared.serverPath,
                             "userName"   : ServerVars.shared.username]
            fetchRequest.predicate = pendingPredicate.withSubstitutionVariables(variables)
            
            // Fetch states
            var states: [NSManagedObjectID : pwgUploadState] = [:]
            for result in (try? taskContext.fetch(fetchRequest)) ?? [] {
                guard let uploadID = result["objectID"] as? NSManagedObjectID,
                      let rawValue = (result["requestState"] as? NSNumber)?.int16Value,
                      let state = pwgUploadState(rawValue: rawValue)
                else { continue }
                states[uploadID] = state
            }
            return states
        }
    }
    
    /**
        Retrieve IDs of upload pending requests in given states on the PwgUploadKit private queue
     */
    public func getIDsOfPendingUploads(onlyInStates states: [pwgUploadState] = [], onlyImages: [Int64] = [],
                                       onlyAlbums albums: [Int32] = [],
                                       onlyDeletable: Bool = false, markedForAutoUpload: Bool = false,
                                       inContext taskContext: NSManagedObjectContext) -> ([NSManagedObjectID], [String])
    {
        taskContext.performAndWait { () -> ([NSManagedObjectID], [String]) in
            
            // Create a fetch request for the Upload entity sorted by date (oldest first)
            let fetchRequest = Upload.fetchRequest()
            fetchRequest.sortDescriptors = sortDescriptors
            
            // Retrieves only non-completed upload requests
            let variables = ["serverPath" : ServerVars.shared.serverPath,
                             "userName"   : ServerVars.shared.username]
            fetchRequest.predicate = pendingPredicate.withSubstitutionVariables(variables)
            fetchRequest.returnsObjectsAsFaults = false
            fetchRequest.shouldRefreshRefetchedObjects = true
            
            // Fetch objects
            var pendingUploads: [Upload] = (try? taskContext.fetch(fetchRequest) as [Upload]) ?? []

            // Select only those which are deletable?
            if onlyDeletable {
                pendingUploads.removeAll(where: { $0.deleteImageAfterUpload == false })
            }
            
            // Select only those marked for auto-upload
            if markedForAutoUpload {
                pendingUploads.removeAll(where: { $0.markedForAutoUpload == false })
            }
            
            // Select only those in wanted states
            if states.isEmpty == false {
                pendingUploads.removeAll(where: { !states.contains($0.state) })
            }
            
            // Select those related with given Piwigo images
            if onlyImages.isEmpty == false {
                pendingUploads.removeAll(where: { !onlyImages.contains($0.imageId) })
            }
            
            // Select those whose destination is one of the given Piwigo albums
            if albums.isEmpty == false {
                pendingUploads.removeAll(where: { !albums.contains($0.category) })
            }
            
            // Return objectIDs and localIdentifiers
            return (pendingUploads.map(\.objectID),
                    pendingUploads.map({ $0.localIdentifier }))
        }
    }
    
    /**
        Retrieve IDs of completed upload requests marked for deletion on the PwgUploadKit private queue
     */
    public func getIDsOfCompletedUploads(onlyInStates states: [pwgUploadState] = [], onlyImages: [Int64] = [],
                                         onlyAlbums albums: [Int32] = [],
                                         onlyDeletable: Bool = false, notAutoUploaded: Bool = false,
                                         inContext taskContext: NSManagedObjectContext) -> ([NSManagedObjectID], [String])
    {
        taskContext.performAndWait { () -> ([NSManagedObjectID], [String]) in
            
            // Create a fetch request for the Upload entity sorted by date (oldest first)
            let fetchRequest = Upload.fetchRequest()
            fetchRequest.sortDescriptors = sortDescriptors
            
            // Retrieves only non-completed upload requests
            let variables = ["serverPath" : ServerVars.shared.serverPath,
                             "userName"   : ServerVars.shared.username]
            fetchRequest.predicate = completedPredicate.withSubstitutionVariables(variables)
            fetchRequest.returnsObjectsAsFaults = false
            fetchRequest.shouldRefreshRefetchedObjects = true
            
            // Fetch objects
            var completedUploads: [Upload] = (try? taskContext.fetch(fetchRequest) as [Upload]) ?? []
            
            // Select only those which are deletable or not
            if onlyDeletable {
                completedUploads.removeAll(where: { $0.deleteImageAfterUpload == false })
            }
            
            // Select only those which were not auto-uploaded
            if notAutoUploaded {
                completedUploads.removeAll(where: { $0.markedForAutoUpload == true })
            }
            
            // Select only those in wanted states
            if states.isEmpty == false {
                completedUploads.removeAll(where: { !states.contains($0.state) })
            }
            
            // Select those related with given Piwigo images
            if onlyImages.isEmpty == false {
                completedUploads.removeAll(where: { !onlyImages.contains($0.imageId) })
            }
            
            // Select those whose destination is one of the given Piwigo albums
            if albums.isEmpty == false {
                completedUploads.removeAll(where: { !albums.contains($0.category) })
            }
            
            // Return objectIDs and localIdentifiers
            return (completedUploads.map(\.objectID),
                    completedUploads.map({ $0.localIdentifier }))
        }
    }
    
    /**
        Retrieve IDs and Photo Library asset identifiers of completed upload requests marked for deletion.
        The asset identifier is `deleteAssetIdentifier` when set (i.e. a photo shared via the share
        extension that the app resolved to a Photo Library asset), otherwise `localIdentifier`
        (i.e. a photo picked inside the app, whose localIdentifier already is a PHAsset identifier).
        An asset which another request has still to upload is spared: both halves of a Live Photo
        are uploaded separately, and deleting the asset as soon as the first one completes would
        leave the second without anything to prepare.
     */
    public func getIDsOfUploadsToDeleteFromLibrary(inContext taskContext: NSManagedObjectContext) -> ([NSManagedObjectID], [String])
    {
        taskContext.performAndWait { () -> ([NSManagedObjectID], [String]) in
            // Create a fetch request for completed Upload requests sorted by date (oldest first)
            let fetchRequest = Upload.fetchRequest()
            fetchRequest.sortDescriptors = sortDescriptors
            let variables = ["serverPath" : ServerVars.shared.serverPath,
                             "userName"   : ServerVars.shared.username]
            fetchRequest.predicate = completedPredicate.withSubstitutionVariables(variables)
            fetchRequest.returnsObjectsAsFaults = false
            fetchRequest.shouldRefreshRefetchedObjects = true

            // Fetch objects
            var completedUploads: [Upload] = (try? taskContext.fetch(fetchRequest) as [Upload]) ?? []

            // Keep only requests whose original should be deleted from the Photo Library
            completedUploads.removeAll(where: { $0.deleteImageAfterUpload == false })

            // Collect the assets which are still to be uploaded by another request
            let pendingRequest = Upload.fetchRequest()
            pendingRequest.predicate = pendingPredicate.withSubstitutionVariables(variables)
            pendingRequest.returnsObjectsAsFaults = false
            let pendingUploads: [Upload] = (try? taskContext.fetch(pendingRequest) as [Upload]) ?? []
            let assetsStillInUse = Set(pendingUploads.map({ $0.deleteAssetIdentifier ?? $0.localIdentifier }))

            // Spare the assets whose other half is not uploaded yet
            if assetsStillInUse.isEmpty == false {
                completedUploads.removeAll(where: {
                    assetsStillInUse.contains($0.deleteAssetIdentifier ?? $0.localIdentifier)
                })
            }

            // Return objectIDs and the asset identifiers to delete
            return (completedUploads.map(\.objectID),
                    completedUploads.map({ $0.deleteAssetIdentifier ?? $0.localIdentifier }))
        }
    }
    
    /**
     Called by UploadPhotosHandler
     Return the md5sum of the upload requests in cache in the background
     */
    public func getAllMd5sum() -> [String]
    {
        let bckgContext = DataController.shared.newTaskContext()
        return bckgContext.performAndWait {
            // Retrieve all existing uploads
            // Create a fetch request for the Upload entity sorted by localIdentifier
            let fetchRequest = Upload.fetchRequest()
            fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Upload.localIdentifier), ascending: true)]
            
            // Select upload requests:
            /// — for the current server and user only
            var andPredicates = [NSPredicate]()
            andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
            andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
            fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
            fetchRequest.returnsObjectsAsFaults = false
            fetchRequest.shouldRefreshRefetchedObjects = true
            
            // Perform the fetch.
            do {
                let cachedUploads = try bckgContext.fetch(fetchRequest)
                return cachedUploads.map(\.md5Sum)
            }
            catch {
                #if DEBUG
                debugPrint("••> Error fetching uploads: \(error)")
                #endif
                return []
            }
        }
    }
    
    /**
        Retrieve IDs of upload pending requests in given states on the PwgUploadKit private queue
     */
    public func getPropertiesOfUpload(withID uploadID: NSManagedObjectID,
                                      inContext taskContext: NSManagedObjectContext) throws -> UploadProperties?
    {
        try taskContext.performAndWait { () throws -> UploadProperties? in
            // Get Upload instance
            guard let upload = try taskContext.existingObject(with: uploadID) as? Upload
            else { return nil }
            // Return Upload properties
            return upload.getProperties()
        }
    }
    
    
    // MARK: - Clear Upload Requests
    /**
     Clear cached Core Data upload entry
     */
    public func clearAll() {
        // Create a fetch request for the Upload entity
        let fetchRequest = Upload.fetchRequest()
        
        // Priority to uploads requested manually, recent ones first
        var sortDescriptors = [NSSortDescriptor(key: #keyPath(Upload.markedForAutoUpload), ascending: true)]
        sortDescriptors.append(NSSortDescriptor(key: #keyPath(Upload.requestDate), ascending: false))
        fetchRequest.sortDescriptors = sortDescriptors
        
        // Select upload requests:
        /// — for the current server and user only
        var andPredicates = [NSPredicate]()
        andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
        andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
        
        // Create batch delete request
        let batchDeleteRequest = NSBatchDeleteRequest(fetchRequest: fetchRequest as! NSFetchRequest<any NSFetchRequestResult>)
        
        // Execute batch delete request
        let bckgContext = DataController.shared.newTaskContext()
        try? bckgContext.executeAndMergeChanges(using: batchDeleteRequest)
    }
    
    /**
     Delete a batch of upload requests from the Core Data store on a background queue.
     */
    public func deleteUploads(withID uploadIDs: [NSManagedObjectID],
                              inContext taskContext: NSManagedObjectContext) throws(PwgKitError) {
        // Any upload request to delete?
        guard uploadIDs.isEmpty == false
        else { return }
        
        // Create batch delete request
        let batchDeleteRequest = NSBatchDeleteRequest(objectIDs: uploadIDs)
        
        // Execute batch delete request
        // Associated files will be deleted
        try taskContext.executeAndMergeChanges(using: batchDeleteRequest)
    }
    
    /**
     Attribute upload requests with API key as username to Piwigo user
     Used to fix situations where a user logins with API keys before v4.1.2 (since Piwigo 16)
     To be called on a background queue so it won’t block the main thread.
     */
    public func attributeAPIKeyUploadRequests(toUserWithID userURIstr: String,
                                              inContext taskContext: NSManagedObjectContext) {
        // To be called on a background queue so it won’t block the main thread.
        taskContext.performAndWait {
            
            // Retrieve IDs of upload requests in persistent store
            let fetchRequest = NSFetchRequest<NSManagedObjectID>(entityName: "Upload")
            fetchRequest.resultType = .managedObjectIDResultType
            
            // Retrieve all albums associated to the current API key:
            /// — from the current server
            var andPredicates = [NSPredicate]()
            andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
            andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.login))
            fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
            
            do {
                // Perform the fetch.
                let uploadIDs = try taskContext.fetch(fetchRequest)
                
                // Retrieve Piwigo user object
                guard let userURI = URL(string: userURIstr),
                      let userID = taskContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: userURI),
                      let piwigoUser = try? taskContext.existingObject(with: userID) as? User
                else { return }
                
                // Attribute API key upload requests to the Piwigo user
                let batchSize = 100
                for batch in stride(from: 0, to: uploadIDs.count, by: batchSize) {
                    let endIndex = min(batch + batchSize, uploadIDs.count)
                    let batchIDs = Array(uploadIDs[batch..<endIndex])
                    
                    for objectID in batchIDs {
                        let upload = taskContext.object(with: objectID)
                        upload.setValue(piwigoUser, forKey: "user")
                    }
                    
                    // Save modifications from the context’s parent store
                    try taskContext.writeWithBackgroundTime { try taskContext.save() }
                    
                    // Reset the taskContext to free the cache and lower the memory footprint.
                    taskContext.reset()

                    // Save cached data in the main thread
                    Task { @MainActor in
                        DataController.shared.mainContext.saveIfNeeded()
                    }
                }
            } catch {
                #if DEBUG
                debugPrint("••> Unresolved error \(error.localizedDescription)")
                #endif
            }
        }
    }
}
